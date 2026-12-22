LISP            ?= sbcl
QUICKLISP_SETUP ?= $(HOME)/quicklisp/setup.lisp
# Disable Quicklisp's local-projects searcher: tests resolve systems from the
# checkout and dists, and ECL on Windows returns NIL for file-write-date on a
# directory, which breaks the local-projects index freshness check.
QL_INIT = --load "$(QUICKLISP_SETUP)" --eval '(setf ql:*local-project-directories* nil)'
# Use the shell so a Lisp path containing spaces is not split by notdir.
LISP_NAME       := $(shell basename "$(LISP)")

ifneq (,$(filter sbcl sbcl.exe,$(LISP_NAME)))
LISP_BATCH_FLAGS ?= --non-interactive
LISP_HEAP_FLAGS  ?= --dynamic-space-size 4096
else ifneq (,$(filter ecl ecl.exe,$(LISP_NAME)))
LISP_BATCH_FLAGS ?= --norc
LISP_HEAP_FLAGS  ?=
else ifneq (,$(filter ccl lx86cl lx86cl64 lx86cl64.exe lx86cl.exe wx86cl wx86cl64 wx86cl64.exe wx86cl.exe darm64cl,$(LISP_NAME)))
# Kernel binaries carry their image beside themselves; the FreeBSD/Homebrew
# `ccl` wrapper sets its own image directory.
ifneq (,$(filter lx86cl lx86cl64 lx86cl64.exe lx86cl.exe wx86cl wx86cl64 wx86cl64.exe wx86cl.exe darm64cl,$(LISP_NAME)))
CCL_DEFAULT_DIRECTORY ?= $(dir $(abspath $(LISP)))
export CCL_DEFAULT_DIRECTORY
endif
LISP_BATCH_FLAGS ?= -n --batch
LISP_HEAP_FLAGS  ?=
else
LISP_BATCH_FLAGS ?= --non-interactive
LISP_HEAP_FLAGS  ?=
endif

LISP_FLAGS ?= $(LISP_HEAP_FLAGS)
PNET_BACKEND ?= puma
SSL_BACKEND ?= lisp
export PNET_BACKEND SSL_BACKEND

BUILD_DIR ?= $(CURDIR)/build
FASL_CACHE ?= $(BUILD_DIR)/fasl/$(PNET_BACKEND)-$(SSL_BACKEND)
ASDF_OUTPUT_TRANSLATIONS := (:output-translations (t ("$(FASL_CACHE)/" :implementation :**/ :*.*.*)) :ignore-inherited-configuration)
export ASDF_OUTPUT_TRANSLATIONS

BURZAY_ROOT ?= $(CURDIR)
export BURZAY_ROOT

RUN = "$(LISP)" $(LISP_FLAGS) $(LISP_BATCH_FLAGS) \
      $(QL_INIT) \
      --load tests/pnet-backend.lisp

.DEFAULT_GOAL := test

.PHONY: test clean-cache clean

test:
	$(RUN) --eval '(ql:quickload :burzay-tests)' \
	  --eval '(asdf:test-system :burzay-tests)' \
	  --eval '(uiop:quit 0)'

clean-cache:
	rm -rf "$(FASL_CACHE)"

clean:
	rm -rf "$(BUILD_DIR)"
