(defpackage #:burzay
  (:use #:cl)
  (:export #:resolve-host
           #:resolve-host-addresses
           #:resolve-host-canonical
           #:resolve-host-dns
           #:numeric-address-p
           #:*dns-resolver-endpoint*))
