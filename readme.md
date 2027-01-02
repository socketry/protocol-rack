# Protocol::Rack

Provides abstractions for working with the Rack specification on top of [`Protocol::HTTP`](https://github.com/socketry/protocol-http). This would, in theory, allow you to run any `Protocol::HTTP` compatible application on top any rack-compatible server.

[![Development Status](https://github.com/socketry/protocol-rack/workflows/Test/badge.svg)](https://github.com/socketry/protocol-rack/actions?workflow=Test)

## Features

  - Supports Rack v2 and Rack v3 application adapters.
  - Supports Rack environment to `Protocol::HTTP::Request` adapter.

## Usage

Please see the [project documentation](https://socketry.github.io/protocol-rack/) for more details.

  - [Getting Started](https://socketry.github.io/protocol-rack/guides/getting-started/index) - This guide explains how to get started with `protocol-rack` and integrate Rack applications with `Protocol::HTTP` servers.

  - [Request and Response Handling](https://socketry.github.io/protocol-rack/guides/request-response/index) - This guide explains how to work with requests and responses when bridging between Rack and `Protocol::HTTP`, covering advanced use cases and edge cases.

## Releases

Please see the [project releases](https://socketry.github.io/protocol-rack/releases/index) for all releases.

### v0.25.0

  - Return chunks yielded from nested fibers when reading enumerable response bodies, e.g. Rails' `render stream: true`, which were previously lost. Reading an enumerable body after an error no longer enumerates it again.
  - Fix `HTTP_HOST` using the `host` header instead of the `:authority` pseudo-header when an HTTP/2 request provides both, which could differ from `SERVER_NAME`.
  - Fix `SERVER_NAME` and `SERVER_PORT` for an IPv6 authority such as `[::1]:9292`, which were `[` and `:1]:9292`. An empty port, e.g. `example.com:`, no longer sets `SERVER_PORT`.
  - Clarify that the Rack `env` includes any request trailers received before it is constructed, e.g. over HTTP/2 when the entire request arrives at once, but not trailers which arrive later. Received trailers are not distinguished from headers, since a field means the same thing wherever it appears in the message. The v0.21.0 release note saying that trailers are ignored was only accurate for trailers which arrive later, and the `env` is now constructed from `request.headers` rather than `request.headers.header`, which only excludes trailers for messages being sent. No behaviour change.
  - Return an empty Rack body, rather than `nil`, when converting a `Protocol::HTTP::Response` without a body using `Protocol::Rack::Adapter.make_response`.

### v0.24.0

  - **Breaking change:** Request headers with underscores in the name, e.g. `x_custom`, are no longer included in the Rack `env`, like nginx. They were indistinguishable from headers with dashes, so a client could use `x_forwarded_for` to provide `HTTP_X_FORWARDED_FOR`, even if a proxy removes `x-forwarded-for`. Applications can access them using the original request, e.g. `env["protocol.http.request"].headers["x_custom"]`.
  - Header names such as `hoſt` (with a long s) are no longer converted to `HTTP_HOST`.
  - Combine repeated request headers in linear time. Previously, the time taken was quadratic in the number of values, so a small HTTP/2 request could use a large amount of CPU time.

### v0.23.1

  - Fix failed `rack.input` reads leaving HTTP/1 connections open, allowing connection and memory exhaustion ([GHSA-rqf6-ghmm-r36j](https://github.com/socketry/protocol-rack/security/advisories/GHSA-rqf6-ghmm-r36j)).
  - Publish gems without RubyGems certificate signing, using Sigstore and GitHub provenance attestations instead.

### v0.23.0

  - Respect the result of rewinding the underlying request body.
  - Avoid enumerating a response body after it has been closed.
  - Add the missing `console` runtime dependency.

### v0.22.1

  - Rack 2 should not use `to_ary`.

### v0.22.0

  - Prefer `Protocol::HTTP::Body::Buffered` where possible for enumerable bodies, mainly to avoid creating `Enumerable`s.

### v0.21.1

  - Fix missing `body#close` for streaming bodies.

### v0.21.0

  - For the purpose of constructing the rack request environment, trailers are ignored.

### v0.20.0

  - Convert header values into strings using `to_s` so that `Headers#each` can yield non-string values if necessary.

### v0.19.0

  - Use `Headers#add` instead of `Headers#[]=` in Rack3 and Rack31 adapters, which is the correct interface for appending headers.

## Contributing

We welcome contributions to this project.

1.  Fork the repository.
2.  Create your feature branch (`git checkout -b my-new-feature`).
3.  Commit your changes (`git commit -am 'Add some feature.'`).
4.  Push to the branch (`git push origin my-new-feature`).
5.  Create a new pull request.

### Running Tests

To run the test suite:

``` bash
$ bundle exec sus
```

### Making Releases

To make a new release:

``` bash
$ bundle exec bake gem:github:release:patch # or minor or major
```

See [bake-gem-github](https://github.com/socketry/bake-gem-github) for setup and release instructions.

### Developer Certificate of Origin

In order to protect users of this project, we require all contributors to comply with the [Developer Certificate of Origin](https://developercertificate.org/). This ensures that all contributions are properly licensed and attributed.

### Community Guidelines

This project is best served by a collaborative and respectful environment. Treat each other professionally, respect differing viewpoints, and engage constructively. Harassment, discrimination, or harmful behavior is not tolerated. Communicate clearly, listen actively, and support one another. If any issues arise, please inform the project maintainers.

## See Also

  - [protocol-http](https://github.com/socketry/protocol-http) — General abstractions for HTTP client/server implementations.
  - [async-http](https://github.com/socketry/async-http) — Asynchronous HTTP client and server, supporting multiple HTTP protocols & TLS, which can host the Rack application adapters (and is used by this gem for testing).
