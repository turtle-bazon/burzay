(in-package #:burzay)

;;; Asynchronous hostname resolution for balkort, bursyk and other clients.
;;;
;;; Resolvers run asynchronously and deliver results on the event loop.
;;; :SYSTEM uses the OS resolver on a worker thread (default, cached for the
;;; process lifetime). A function (host on-success on-error) can be passed as a
;;; custom resolver. :DNS performs async DNS A queries via cl-pnet-dns with
;;; TTL-based caching when cl-pnet-dns is available and an endpoint is provided.

(defparameter *resolved* (cl-cht:make-cht :test 'equal :size 64 :mode :auto)
  "System-resolver cache: host -> address string (process lifetime).")

(defparameter *resolved-all* (cl-cht:make-cht :test 'equal :size 64 :mode :auto)
  "System-resolver cache: (family host) -> list of address strings.

Kept apart from *RESOLVED*, which answers RESOLVE-HOST with one address: a
caller that wants the fallback order needs every answer, and reshaping the
older cache would change what the single-address callers see.")

(defparameter *dns-cache* (cl-cht:make-cht :test 'equal :size 64 :mode :auto)
  "DNS cache: (family host endpoint-key) -> (address . expiry-universal-time).

FAMILY is part of the key because an A answer says nothing about the same
name's AAAA answer: serving one for the other would hand an IPv4 address to a
caller that asked for IPv6.")

(defparameter *dns-resolver-endpoint* nil
  "Default dns-endpoint for :DNS resolution, or NIL.")

(defun numeric-address-p (host)
  "True when HOST is already an IPv4 dotted quad or an IPv6 literal."
  (and (stringp host)
       (plusp (length host))
       (or (every (lambda (ch)
                    (or (digit-char-p ch) (char= ch #\.)))
                  host)
           (find #\: host))))

(defun %address-string (address)
  (typecase address
    (string address)
    ((vector (unsigned-byte 8))
     ;; 16 octets is an IPv6 address; formatting it as a dotted quad would
     ;; hand the socket layer a name it cannot parse.
     (if (= (length address) 16)
         (format nil "~{~X~^:~}"
                 (loop for i from 0 below 16 by 2
                       collect (logior (ash (aref address i) 8)
                                       (aref address (1+ i)))))
         (format nil "~{~D~^.~}" (coerce address 'list))))
    (t (princ-to-string address))))

(defun %lookup (host &optional family)
  "HOST's first address from the system resolver, blocking.

CL-PNET-SOCKETS owns the platform binding; BURZAY only decides when to call
it.  FAMILY, when :INET or :INET6, asks for that address family alone, so a
caller that needs a matching source address gets one.  Signals when the
platform has no system resolver binding."
  (cl-pnet-sockets:lookup-host-canonical host :family family))

(defun %dns-cache-key (host endpoint family)
  (list family (string-downcase (or host "")) endpoint))

(defun %dns-cached (host endpoint family)
  (let ((entry (cl-cht:cht-gethash (%dns-cache-key host endpoint family) *dns-cache*)))
    (when (and entry (> (cdr entry) (get-universal-time)))
      (car entry))))

(defun %dns-cache-put (host endpoint family address ttl)
  (let ((expiry (+ (get-universal-time) (max 1 (or ttl 60)))))
    (setf (cl-cht:cht-gethash (%dns-cache-key host endpoint family) *dns-cache*)
          (cons address expiry))
    address))

(defun resolve-host-dns (host endpoint on-success on-error &key family)
  "Resolve HOST via DNS to ENDPOINT asynchronously.
FAMILY :INET6 asks for an AAAA record; :INET, :ANY and NIL ask for A.
Results are cached by TTL, separately per family. Requires cl-pnet-dns."
  (cond
    ((or (null host) (numeric-address-p host))
     (funcall on-success host))
    ((%dns-cached host endpoint family)
     (funcall on-success (%dns-cached host endpoint family)))
    (t
     (unless (find-package :cl-pnet-dns)
       (return-from resolve-host-dns
         (funcall on-error (make-condition 'simple-error
                                           :format-control "cl-pnet-dns not loaded"))))
     (let* ((make-query (find-symbol "MAKE-DNS-QUERY" :cl-pnet-dns))
            (encode (find-symbol "ENCODE-DNS-MESSAGE" :cl-pnet-dns))
            (decode (find-symbol "DECODE-DNS-MESSAGE" :cl-pnet-dns))
            (query-async (find-symbol "DNS-QUERY-ASYNC" :cl-pnet-dns))
            (msg-answers (find-symbol "DNS-MESSAGE-ANSWERS" :cl-pnet-dns))
            (rr-type (find-symbol "DNS-RR-TYPE" :cl-pnet-dns))
            (rr-ttl (find-symbol "DNS-RR-TTL" :cl-pnet-dns))
            (rr-rdata (find-symbol "DNS-RR-RDATA" :cl-pnet-dns))
            (aaaa-p (eq family :inet6))
            (type (symbol-value (find-symbol (if aaaa-p
                                                 "+DNS-TYPE-AAAA+"
                                                 "+DNS-TYPE-A+")
                                             :cl-pnet-dns)))
            (record-type (if aaaa-p "AAAA" "A"))
            (id (random 65536))
            (msg (funcall make-query host :type type :id id))
            (wire (funcall encode msg)))
       (funcall query-async endpoint wire
                :on-answer
                (lambda (answer-wire)
                  (handler-case
                      (let* ((resp (funcall decode answer-wire))
                             (answers (and resp (funcall msg-answers resp)))
                             (a (find type answers :key rr-type)))
                        (if (and a (funcall rr-rdata a))
                            (let ((addr (%address-string (funcall rr-rdata a)))
                                  (ttl (or (funcall rr-ttl a) 60)))
                              (%dns-cache-put host endpoint family addr ttl)
                              (funcall on-success addr))
                            (funcall on-error (make-condition 'simple-error
                                                              :format-control "no ~A record for ~A"
                                                              :format-arguments
                                                              (list record-type host)))))
                    (error (e) (funcall on-error e))))
                :on-error on-error)))))

(defun %normalize-resolver (resolver)
  "Return (values kind endpoint) for RESOLVER spec."
  (cond
    ((or (null resolver) (eq resolver :system)) (values :system nil))
    ((eq resolver :dns) (values :dns *dns-resolver-endpoint*))
    ((functionp resolver) (values :function resolver))
    ((and (consp resolver) (eq (first resolver) :dns))
     (values :dns (or (getf (rest resolver) :endpoint) *dns-resolver-endpoint*)))
    (t (values :system nil))))

(defun resolve-host (host on-success on-error &key resolver family)
  "Call ON-SUCCESS with HOST's address, on the event loop.

RESOLVER may be :SYSTEM (default), :DNS (or (:DNS :ENDPOINT ep)), or a function
(HOST ON-SUCCESS ON-ERROR). HOST may already be an address, in which case it is
returned at once. FAMILY, when :INET or :INET6, asks the system resolver for
that family and asks :DNS for the matching A or AAAA record; a custom resolver
sees no family and chooses for itself.
Callbacks run on the event loop."
  (when (or (null host) (numeric-address-p host))
    (return-from resolve-host (funcall on-success host)))
  (multiple-value-bind (kind arg) (%normalize-resolver resolver)
    (case kind
      (:function (funcall arg host on-success on-error))
      (:dns
       (if arg
           (resolve-host-dns host arg on-success on-error :family family)
           (funcall on-error (make-condition 'simple-error
                                             :format-control "no DNS resolver endpoint configured"))))
      (t
       (let ((key (list family host))
             (cached (cl-cht:cht-gethash (list family host) *resolved*)))
         (if cached
             (funcall on-success cached)
             (bt:make-thread
              (lambda ()
                (handler-case
                    (let ((address (%lookup host family)))
                      (cl-pnet:timer-start
                       0 0
                       (lambda ()
                         (setf (cl-cht:cht-gethash key *resolved*) address)
                         (funcall on-success address))))
                  (error (e)
                    (cl-pnet:timer-start
                     0 0
                     (lambda () (funcall on-error e))))))
              :name (format nil "resolve ~A" host))))))))


(defun resolve-host-addresses (host on-success on-error &key resolver family)
  "Call ON-SUCCESS with every address HOST resolves to, on the event loop.

The argument is a list of numeric address strings in the order the resolver
returned them, so a caller can try the first and fall back to the next when
the connection is refused: a dual-stack name has an IPv6 and an IPv4 entry,
and the peer may listen on only one.  FAMILY restricts the list to :INET or
:INET6, as RESOLVE-HOST does.

:SYSTEM asks the platform for the whole list; :DNS and a function resolver
answer with one address (or with whatever list the function hands over), so
the caller's fallback loop sees the same shape.  A HOST that is already
numeric is its own single address."
  (when (or (null host) (numeric-address-p host))
    (return-from resolve-host-addresses (funcall on-success (list host))))
  (flet ((as-list (address)
           (if (listp address) address (list address))))
    (multiple-value-bind (kind arg) (%normalize-resolver resolver)
      (case kind
        (:function
         (funcall arg host
                  (lambda (address)
                    (funcall on-success (as-list address)))
                  on-error))
        (:dns
         (if arg
             (resolve-host-dns host arg
                               (lambda (address)
                                 (funcall on-success (list address)))
                               on-error :family family)
             (funcall on-error
                      (make-condition 'simple-error
                                      :format-control "no DNS resolver endpoint configured"))))
        (t
         (let* ((key (list family host))
                (cached (cl-cht:cht-gethash key *resolved-all*)))
           (if cached
               (funcall on-success cached)
               (bt:make-thread
                (lambda ()
                  (handler-case
                      (let ((addresses (cl-pnet-sockets:lookup-host-addresses
                                        host :family family)))
                        (when (null addresses)
                          (error 'simple-error
                                 :format-control "getaddrinfo returned no address for ~A"
                                 :format-arguments (list host)))
                        (let ((addresses (coerce addresses 'list)))
                          (cl-pnet:timer-start
                           0 0
                           (lambda ()
                             (setf (cl-cht:cht-gethash key *resolved-all*)
                                   addresses)
                             (funcall on-success addresses)))))
                    (error (e)
                      (cl-pnet:timer-start
                       0 0
                       (lambda () (funcall on-error e))))))
                :name (format nil "resolve ~A" host)))))))))


;;; ---- Canonical names ----
;;;
;;; ssh's CanonicalizePermittedCNAMEs needs the name getaddrinfo obtained
;;; after following a CNAME, not just the address.  CL-PNET-SOCKETS asks the
;;; same system resolver for that field; this wrapper keeps it asynchronous.

(defun resolve-host-canonical (host on-success on-error &key family)
  "Call ON-SUCCESS with HOST's address and canonical name, on the loop.

ON-SUCCESS receives two arguments: the numeric address and the canonical DNS
name reported by the system resolver, or NIL when it reported none.  FAMILY,
when :INET or :INET6, restricts the answer to that address family, so
CanonicalizeHostname follows the same family as the connection will.
This is the resolver CanonicalizePermittedCNAMEs needs; RESOLVE-HOST remains
the address-only path used by the rest of this system."
  (when (or (null host) (numeric-address-p host))
    (return-from resolve-host-canonical
      (funcall on-success host nil)))
  (bt:make-thread
   (lambda ()
     (handler-case
         (multiple-value-bind (address canonical)
             (cl-pnet-sockets:lookup-host-canonical host :family family)
           (cl-pnet:timer-start
            0 0
            (lambda ()
              (setf (cl-cht:cht-gethash (list family host) *resolved*) address)
              (funcall on-success address canonical))))
       (error (condition)
         (cl-pnet:timer-start
          0 0
          (lambda () (funcall on-error condition))))))
   :name (format nil "resolve canonical ~A" host)))
