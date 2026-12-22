;;;; Select the cl-pnet backend before loading any system, as the backend is
;;;; fixed at compile time. PNET_BACKEND defaults to puma; SSL_BACKEND to lisp.

(require :asdf)

(defun pnet-test-backend-name ()
  (string-downcase (or (uiop:getenv "PNET_BACKEND") "puma")))

(defun pnet-test-ssl-backend-name ()
  (string-downcase (or (uiop:getenv "SSL_BACKEND") "lisp")))

(defparameter *selected-pnet-backend*
  (let ((name (pnet-test-backend-name)))
    (cond ((string= name "libev") (pushnew :pnet-backend-libev *features*))
          ((string= name "libuv") (pushnew :pnet-backend-libuv *features*))
          ((string= name "puma") (pushnew :pnet-backend-puma *features*))
          (t (error "PNET_BACKEND is ~S; expected \"libev\", \"libuv\" or \"puma\"" name)))
    name))

(defparameter *selected-ssl-backend*
  (let ((name (pnet-test-ssl-backend-name)))
    (cond ((string= name "lisp") name)
          ((string= name "ffi") (pushnew :ssl-backend-ffi *features*) name)
          (t (error "SSL_BACKEND is ~S; expected \"lisp\" or \"ffi\"" name)))))

;; Point ASDF at this checkout rather than at a system-index cache.
(defparameter *burzay-repo-root*
  (uiop:ensure-directory-pathname
   (or (uiop:getenv "BURZAY_ROOT")
       (and *load-truename*
            (truename (merge-pathnames
                       "../" (make-pathname :name nil :type nil
                                            :defaults *load-truename*))))
       (error "Cannot locate the repository: set BURZAY_ROOT"))))

(asdf:initialize-source-registry
 (list :source-registry
       (list :tree (namestring *burzay-repo-root*))
       :inherit-configuration))

(format t "~&[pnet-backend] backend=~A ssl=~A~%"
        *selected-pnet-backend* *selected-ssl-backend*)

(provide 'burzay-test-backend)
