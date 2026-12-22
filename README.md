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
`*dns-resolver-endpoint*`. Create that endpoint with `cl-pnet-dns`:

```lisp
(setf burzay:*dns-resolver-endpoint*
      (cl-pnet-dns:make-dns-endpoint
       :protocol :udp :host "9.9.9.9" :port 53 :timeout 5))

(burzay:resolve-host
 "example.org"
 (lambda (address)
   (format t "Resolved to ~A~%" address))
 (lambda (condition)
   (format *error-output* "DNS resolution failed: ~A~%" condition))
 :resolver :dns
 :family :inet6)
```

`:protocol` selects the transport for this query, not whether the server
supports the protocol: both `:udp` and `:tcp` use port 53. DNS servers commonly
listen on both UDP and TCP, and either endpoint can be used:

```lisp
(cl-pnet-dns:make-dns-endpoint
 :protocol :tcp :host "9.9.9.9" :port 53 :timeout 5)
```

UDP is the usual first choice; use a `:protocol :tcp` endpoint when TCP is
required, such as after a truncated UDP response (the UDP transport does not
automatically retry over TCP).

To use an endpoint for one call without changing the default, pass
`(:dns :endpoint endpoint)` as `:resolver`:

```lisp
(let ((endpoint (cl-pnet-dns:make-dns-endpoint
                 :protocol :udp :host "9.9.9.9" :port 53)))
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

## License

GPL-3.0-or-later. See `LICENSE`.
