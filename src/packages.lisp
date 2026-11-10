(defpackage #:balkort.resolve
  (:use #:cl)
  (:export #:resolve-host
           #:resolve-host-dns
           #:numeric-address-p
           #:*dns-resolver-endpoint*))
