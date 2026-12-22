(asdf:defsystem #:burzay-tests
  :description "Tests for burzay"
  :version "0.0.1.0"
  :license "GPL-3.0-or-later"
  :depends-on (#:burzay #:cl-pnet #:cl-pnet-sockets #:cl-pnet-dns
               #:bordeaux-threads #:cl-cht #:fiveam)
  :serial t
  :components ((:module "tests"
                :serial t
                :components ((:file "packages")
                             (:file "burzay-test"))))
  :perform (test-op (op c)
             (unless (uiop:symbol-call
                      :fiveam :run!
                      (uiop:find-symbol* :burzay-test-suite :burzay-tests))
               (error "Tests failed for ~A" c))))
