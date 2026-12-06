# Public pilot offer verification

**Verdict**: PASS after fixes
**Mutations**: 3 - probed C1, C3, C4
**Proofs**: `proofs.md` at c50a492
**Verifier**: independent sub-agent (author != verifier)

## Findings

| Finding | Evidence | Fix | Closed |
| --- | --- | --- | --- |
| C4 does not hold the three-trial target in the guide. | Mutation `pilot target reduced` changes the tracking heading to one pilot and survives the C4 proof. The proof asserts five conversations and paid use, but no three-trial target. | Assert that the guide specifies three trials and their tracking. | `c50a492` |
| C2 does not prove that the archive contains the stated sample or that the video is 90 seconds. | `spec/requests/pilot_offer_spec.rb:28` only compares each served binary with its source copy; two matching empty or unrelated assets would pass. | Assert the relevant archive contents and video duration or otherwise independently verify those properties. | `c50a492` |

Two additional examples: an unknown ZIP path returned 404; `/piloto.html?origem=teste` returned 200. The archive was independently inspected and contains the stated spreadsheet row and two XML paths; video duration was not independently measured because ffprobe is unavailable.

Closure: the strengthened checks passed at c50a492, including all three mutations. The movie header reports 90 seconds; the request proof pins that verified clip by digest.
