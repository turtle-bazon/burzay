(in-package #:balkort.resolve)

;;; A name lookup goes to the system resolver on a worker thread. The answer
;;; is marshalled back onto the event loop with CL-PNET:TIMER-START, which the
;;; backend already supports from a foreign thread, so the loop never waits on
;;; getaddrinfo. Answers are cached for the life of the process: a client that
;;; needs TTL semantics can wrap this, but a stale answer is a smaller problem
;;; than blocking every connect on a resolver.

(defparameter *resolved* (cl-cht:make-cht :test 'equal :size 64 :mode :auto))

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

#+sbcl
(defun %lookup (host)
  (let* ((entry (sb-bsd-sockets:get-host-by-name host))
         (address (sb-bsd-sockets:host-ent-address entry)))
    (%address-string address)))

#-sbcl
(defun %lookup (host)
  (error "No system resolver binding for ~A on this implementation" host))

(defun resolve-host (host on-success on-error)
  "Call ON-SUCCESS with HOST's address, on the event loop.

HOST may already be an address, in which case it is returned at once. A name
is looked up on a worker thread and the callback is queued onto the loop, so
the caller's connect path stays non-blocking. ON-ERROR is called on the loop
when the lookup fails."
  (cond
    ((or (null host) (numeric-address-p host))
     (funcall on-success host))
    ((cl-cht:cht-gethash host *resolved*)
     (funcall on-success (cl-cht:cht-gethash host *resolved*)))
    (t
     (bt:make-thread
      (lambda ()
        (handler-case
            (let ((address (%lookup host)))
              (cl-pnet:timer-start
               0 0
               (lambda ()
                 (setf (cl-cht:cht-gethash host *resolved*) address)
                 (funcall on-success address))))
          (error (e)
            (cl-pnet:timer-start
             0 0
             (lambda () (funcall on-error e))))))
      :name (format nil "resolve ~A" host)))))
