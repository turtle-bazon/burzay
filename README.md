# burzay

Asynchronous hostname resolution for Common Lisp on the `cl-pnet` event loop.

`burzay` resolves names into numeric addresses without blocking the caller.
It can use the operating system's resolver on a worker thread, send DNS queries
through `cl-pnet-dns`, or delegate resolution to a caller-supplied function.
Callbacks are delivered on the event loop.

## Resolvers

- `:SYSTEM` (default) uses the operating system resolver on a worker thread.
  Answers are cached for the lifetime of the process.
- `:DNS` sends asynchronous DNS queries through `cl-pnet-dns`. Answers are
  cached according to their TTL and kept separately for IPv4 and IPv6.
- A function `(host on-success on-error)` can implement a custom resolver.
- `(:DNS :ENDPOINT endpoint)` selects a DNS resolver endpoint for one call; the
  default endpoint is `*dns-resolver-endpoint*`.

## API

- `resolve-host` returns one address for a hostname.
- `resolve-host-addresses` returns every address a hostname resolves to, in
  resolver order, so a caller can try each one in turn.
- `resolve-host-canonical` also returns the canonical name reported by the
  system resolver.
- `resolve-host-dns` performs a DNS query directly against an endpoint.
- `numeric-address-p` reports whether a string is already a numeric IPv4 or
  IPv6 address.
- `*dns-resolver-endpoint*` holds the default endpoint for `:DNS` resolution.

`FAMILY` may be `:INET` or `:INET6` to restrict resolution to one address
family. Numeric addresses are returned immediately without resolving them.

## Example

Call `resolve-host` with the resolver to use. `ON-SUCCESS` receives the
resolved address and `ON-ERROR` receives a condition.

### System resolver

`:resolver :system` is the default:

```lisp
(burzay:resolve-host
 "example.org"
 (lambda (address)
   (format t "Resolved to ~A~%" address))
 (lambda (condition)
   (format *error-output* "Resolution failed: ~A~%" condition))
 :resolver :system)
```

### DNS resolver

With `:resolver :dns`, `burzay` uses the endpoint in
`*dns-resolver-endpoint*`. Create that endpoint from the resolver's IP
address with `cl-pnet-dns`; the default is plain DNS on port 53:

```lisp
(setf burzay:*dns-resolver-endpoint*
      (cl-pnet-dns:make-dns-endpoint
       :host "9.9.9.9" :timeout 5))

(burzay:resolve-host
 "example.org"
 (lambda (address)
   (format t "Resolved to ~A~%" address))
 (lambda (condition)
   (format *error-output* "DNS resolution failed: ~A~%" condition))
 :resolver :dns
 :family :inet6)
```

Plain DNS conforms to RFC 1035, RFC 1123 and RFC 7766: the endpoint uses UDP
first and automatically retries over TCP when the response has the TC
(truncated) bit set. Both transports use the standard port 53. Pass
`:protocol :tcp` only when TCP must be forced; `:protocol :dot`,
`:protocol :doq` and `:protocol :doh` select encrypted DNS on their standard
ports.

To use an endpoint for one call without changing the default, pass
`(:dns :endpoint endpoint)` as `:resolver`:

```lisp
(let ((endpoint (cl-pnet-dns:make-dns-endpoint
                 :host "9.9.9.9" :timeout 5)))
  (burzay:resolve-host
   "example.org"
   (lambda (address)
     (format t "Resolved to ~A~%" address))
   (lambda (condition)
     (format *error-output* "DNS resolution failed: ~A~%" condition))
   :resolver (list :dns :endpoint endpoint)))
```

### Custom resolver

`:resolver` may also be a function receiving
`(host on-success on-error)`:

```lisp
(burzay:resolve-host
 "example.org"
 (lambda (address)
   (format t "Resolved to ~A~%" address))
 (lambda (condition)
   (format *error-output* "Resolution failed: ~A~%" condition))
 :resolver (lambda (host on-success on-error)
             (declare (ignore host on-error))
             (funcall on-success "203.0.113.10")))
```

The same `:resolver` and `:family` arguments work with
`resolve-host-addresses`.

## Tests

The FiveAM suite is run through Quicklisp:

```sh
make test LISP=sbcl
make test LISP=ecl
make test LISP=/path/to/ccl/lx86cl64
```

`PNET_BACKEND` defaults to `puma` and `SSL_BACKEND` to `lisp`. The ASDF cache
is keyed by both (`build/fasl/<pnet-backend>-<ssl-backend>`), and tests print
`[pnet-backend] backend=... ssl=...` when they start. The CI workflow runs the
suite under the puma, libev and libuv backends (puma and libuv on Windows)
with SBCL, CCL and ECL on Linux, macOS, Windows and FreeBSD.

## License

GPL-3.0-or-later. See `LICENSE`.
