(defsystem "burzay"
  :description "Asynchronous hostname resolution for balkort, bursyk and other clients"
  :version "0.0.1.0"
  :license "GPL-3.0-or-later"
  :depends-on ("cl-pnet" "cl-pnet-sockets" "cl-pnet-dns"
               "bordeaux-threads" "cl-cht")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "packages")
                             (:file "resolve")))))
