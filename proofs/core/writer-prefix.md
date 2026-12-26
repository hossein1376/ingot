# Right-aligned field storage

[WriterPrefix.v](WriterPrefix.v) models the temporary storage used by
[the writer](../../std/io.ingot) during one right-aligned field. Inputs
are fragment lengths, VM request outcomes and the results of rendering,
padding and submitting the buffered prefix. It tracks the initialized
byte count. It does not model byte contents.

`append_bounds` preserves `used + remaining = width` for a buffered
fragment. The sum fits signed 64 bits even at the largest width.
`inline_bound` shows why widths through 257 need only the 256 inline
bytes. `crossing` drains without adding the incoming length to `used`.
Further streaming, including any failure, has no prefix storage left.

`growth` checks doubling with saturation, the 16 KiB minimum and the
2⁶²-byte slice limit. `storage` checks every finite fragment sequence
from the inline state. A successful replacement holds both mappings
during the copy of the initialized prefix. The new capacity strictly
increases, so its size identifies the mapping within this field.
The empty drain can skip release because zero pending bytes imply
inline storage at every fragment boundary.
`balanced` pairs acquisitions and releases in order with identical
lengths. `no_retry` permits only releases after a failure, including a
drain that may already have written some bytes.

The model assumes fresh, disjoint, zero-filled VM storage on success,
no retained mapping on rejection, and successful unmapping of valid
ranges. A mapping at address zero is rejected and unmapped immediately
inside the VM request, before any transfer to the field.
The writer has exclusive access to the field while updating it.
Copies respect slice bounds and downstream calls borrow bytes only
until return. The proof abstracts over the VM wrapper, pointer validity,
short writes inside the downstream writer and compiler lowering.
