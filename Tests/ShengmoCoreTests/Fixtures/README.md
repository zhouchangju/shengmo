Doubao response fixtures use the provider's v1 binary layout. They were generated independently of the Swift implementation with Python's standard library `gzip.compress(..., mtime=0)` and big-endian `struct.pack`. Their payloads are synthetic.

- `doubao-ready.bin` is a gzip acknowledgment with sequence 1.
- `doubao-partial.bin` is a gzip transcript with sequence 2.
- `doubao-final.bin` has sequence -3 and only utterance text.
- `doubao-empty-final.bin` has sequence -3 and a zero payload size.
- `doubao-error.bin` is a gzip error with a sequence and provider code 23.
- `doubao-too-large.bin` expands past the 1 MiB decoded payload limit.
