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

```lisp
(burzay:resolve-host
 "example.org"
 (lambda (address)
   (format t "Resolved to ~A~%" address))
 (lambda (condition)
   (format *error-output* "Resolution failed: ~A~%" condition)))
```

Use `:resolver :dns` with `*dns-resolver-endpoint*` set, or
`:resolver (list :dns :endpoint endpoint)`, to resolve through DNS instead of
the system resolver.

## License

GPL-3.0-or-later. See `LICENSE`.
