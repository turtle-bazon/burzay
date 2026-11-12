(defsystem "balkort-resolve"
  :description "Asynchronous hostname resolution for the balkort clients.
The system resolver runs in a worker thread and its answer is delivered on the
event loop, so a name lookup never blocks the loop."
  :version "0.0.1.0"
  :license "GPL-3.0-or-later"
  :depends-on ("cl-pnet" "bordeaux-threads" "cl-cht")
  :serial t
  :components ((:module "src"
                :serial t
                :components ((:file "packages")
                             (:file "resolve")))))
