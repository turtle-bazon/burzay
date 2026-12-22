(in-package #:cl-user)

(defpackage #:burzay-tests
  (:use #:cl #:fiveam #:burzay))

(in-package #:burzay-tests)

(def-suite burzay-test-suite
  :description "Tests for burzay asynchronous hostname resolution")

(in-suite burzay-test-suite)

(defun wait-until (predicate &optional (seconds 5))
  (let ((deadline (+ (get-internal-real-time)
                     (* seconds internal-time-units-per-second))))
    (loop
      (when (funcall predicate) (return t))
      (when (> (get-internal-real-time) deadline) (return nil))
      (sleep 0.01))))

(test resolver-numeric-host-passthrough
  "Numeric and empty hosts are returned immediately without async resolution."
  (let ((got nil) (err nil))
    (burzay:resolve-host "127.0.0.1"
                         (lambda (a) (setf got a))
                         (lambda (e) (setf err e))
                         :resolver :system)
    (is (string= "127.0.0.1" got))
    (is (null err)))
  (let ((got :none) (err nil))
    (burzay:resolve-host "::1"
                         (lambda (a) (setf got a))
                         (lambda (e) (setf err e))
                         :resolver :system)
    (is (string= "::1" got))
    (is (null err)))
  (let ((got :none) (err nil))
    (burzay:resolve-host nil
                         (lambda (a) (setf got a))
                         (lambda (e) (setf err e)))
    (is (null got))
    (is (null err))))

(test resolver-custom-function
  "A custom resolver function receives host and delivers a result via callback."
  (let ((called nil) (got nil) (err nil))
    (burzay:resolve-host "example.test"
                         (lambda (a) (setf got a))
                         (lambda (e) (setf err e))
                         :resolver (lambda (host on-success on-error)
                                     (declare (ignore on-error))
                                     (setf called host)
                                     (funcall on-success "203.0.113.10")))
    (is (string= "example.test" called))
    (is (string= "203.0.113.10" got))
    (is (null err))))

(test resolver-dns-no-endpoint
  ":DNS without an endpoint reports an error."
  (let ((got nil) (err nil)
        (old burzay::*dns-resolver-endpoint*))
    (setf burzay::*dns-resolver-endpoint* nil)
    (unwind-protect
         (progn
           (burzay:resolve-host "example.test"
                                (lambda (a) (setf got a))
                                (lambda (e) (setf err e))
                                :resolver :dns)
           (is (null got))
           (is (not (null err))))
      (setf burzay::*dns-resolver-endpoint* old))))

(test resolver-system-async
  ":SYSTEM resolves a hostname asynchronously on the event loop."
  (let ((got nil) (err nil)
        (loop-thread (bt:make-thread (lambda () (cl-pnet:event-loop-run))
                                     :name "burzay-system-test-loop")))
    (sleep 0.2)
    (unwind-protect
         (progn
           (cl-cht:cht-remhash (list nil "localhost") burzay::*resolved*)
           (burzay:resolve-host "localhost"
                                (lambda (a) (setf got a))
                                (lambda (e) (setf err e))
                                :resolver :system)
           (is (wait-until (lambda () (or got err)) 5))
           (is (null err))
           (is (stringp got))
           (is (plusp (length got))))
      (ignore-errors (cl-pnet:event-loop-stop))
      (ignore-errors (bt:join-thread loop-thread)))))

(defun dns-a-rdata (dotted)
  "4-byte RDATA for an IPv4 dotted-quad string."
  (coerce (mapcar #'parse-integer
                  (uiop:split-string dotted :separator '(#\.)))
          '(vector (unsigned-byte 8))))

(defun dns-aaaa-rdata ()
  "16-byte RDATA for the IPv6 literal 2001:db8::1."
  (coerce #(32 1 13 184 0 0 0 0 0 0 0 0 0 0 0 1)
          '(vector (unsigned-byte 8))))

(defun start-test-dns-server (answers-fn)
  "Start a UDP DNS server on 127.0.0.1:0. Returns socket, port, hit counter and stop-fn."
  (let* ((socket (cl-pnet:make-udp-socket "127.0.0.1" 0))
         (port (cl-pnet:socket-bound-port socket))
         (hits (list 0))
         (running t))
    (labels ((stop ()
               (when running
                 (setf running nil)
                 (ignore-errors (cl-pnet:close-udp-socket socket))))
             (handle (data peer)
               (when running
                 (incf (first hits))
                 (handler-case
                     (let* ((q (cl-pnet-dns:decode-dns-message data))
                            (question (and q (first (cl-pnet-dns:dns-message-questions q))))
                            (name (and question (cl-pnet-dns:dns-question-name question)))
                            (qtype (and question (cl-pnet-dns:dns-question-type question))))
                       (multiple-value-bind (rdata ttl) (funcall answers-fn name qtype)
                         (let* ((answer (when rdata
                                          (cl-pnet-dns:make-dns-rr
                                           :name (or name "")
                                           :type (or qtype cl-pnet-dns:+dns-type-a+)
                                           :class cl-pnet-dns:+dns-class-in+
                                           :ttl (or ttl 60)
                                           :rdata rdata)))
                                (resp (cl-pnet-dns:make-dns-message
                                       :id (if q (cl-pnet-dns:dns-message-id q) 0)
                                       :flags #x8180
                                       :questions (if question (list question) nil)
                                       :answers (if answer (list answer) nil)))
                                (wire (cl-pnet-dns:encode-dns-message resp)))
                           (ignore-errors (cl-pnet:send-to socket wire peer)))))
                   (error () nil)))))
      (cl-pnet:recv-data socket #'handle)
      (values socket port hits #'stop))))

(test resolver-dns-with-endpoint
  ":DNS resolves via the default plain-DNS endpoint and caches by TTL; families stay apart."
  (let ((loop-thread (bt:make-thread (lambda () (cl-pnet:event-loop-run))
                                     :name "burzay-dns-test-loop"))
        (queries nil))
    (sleep 0.2)
    (unwind-protect
         (multiple-value-bind (sock port hits stop)
             (start-test-dns-server
              (lambda (name qtype)
                (when (string-equal name "family.test")
                  (push qtype queries)
                  (cond
                    ((= qtype cl-pnet-dns:+dns-type-aaaa+)
                     (values (dns-aaaa-rdata) 60))
                    ((= qtype cl-pnet-dns:+dns-type-a+)
                     (values (dns-a-rdata "203.0.113.9") 60))))))
           (declare (ignore sock))
           (unwind-protect
                (let* ((endpoint (cl-pnet-dns:make-dns-endpoint
                                  :host "127.0.0.1" :port port :timeout 2))
                       (resolver (list :dns :endpoint endpoint)))
                  (dolist (key (list (list :inet6 "family.test" endpoint)
                                     (list :inet "family.test" endpoint)))
                    (cl-cht:cht-remhash key burzay::*dns-cache*))
                  (let ((got nil) (err nil))
                    (burzay:resolve-host "family.test"
                                         (lambda (a) (setf got a))
                                         (lambda (e) (setf err e))
                                         :resolver resolver
                                         :family :inet6)
                    (is (wait-until (lambda () (or got err)) 5))
                    (is (null err))
                    (is (string= "2001:DB8:0:0:0:0:0:1" got)))
                  (is (equal (list cl-pnet-dns:+dns-type-aaaa+) queries))
                  (let ((hits-after (first hits)))
                    ;; Second :INET6 request is served from its own cache entry.
                    (let ((got nil) (err nil))
                      (burzay:resolve-host "family.test"
                                           (lambda (a) (setf got a))
                                           (lambda (e) (setf err e))
                                           :resolver resolver
                                           :family :inet6)
                      (is (wait-until (lambda () (or got err)) 2))
                      (is (string= "2001:DB8:0:0:0:0:0:1" got))
                      (is (= hits-after (first hits))))
                    ;; :INET must not receive the cached AAAA answer.
                    (let ((got nil) (err nil))
                      (burzay:resolve-host "family.test"
                                           (lambda (a) (setf got a))
                                           (lambda (e) (setf err e))
                                           :resolver resolver
                                           :family :inet)
                      (is (wait-until (lambda () (or got err)) 5))
                      (is (null err))
                      (is (string= "203.0.113.9" got)))
                    (is (equal (list cl-pnet-dns:+dns-type-a+
                                     cl-pnet-dns:+dns-type-aaaa+)
                               queries))))
             (ignore-errors (funcall stop))))
      (ignore-errors (cl-pnet:event-loop-stop))
      (ignore-errors (bt:join-thread loop-thread)))))
