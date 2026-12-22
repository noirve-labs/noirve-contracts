# Slither triage

Tool: Slither 0.11.6, run on 17 December 2026:
`slither . --filter-paths "lib/|test/|script/" --exclude-informational`
It found 215 results in 79 contracts. Upstream LB `src/` is unmodified (see `AUDIT-SCOPE.md`), so findings in upstream files are upstream code. They are listed here so the auditor does not have to repeat the triage. Our verdicts are not a substitute for theirs.

| Impact | Detector | Count | Files |
| --- | --- | --- | --- |
| High | reentrancy-balance | 3 | LBRouter (upstream) |
| High | weak-prng | 1 | LBPair (upstream) |
| High | incorrect-exp | 1 | Uint256x256Math (upstream) |
| High | incorrect-shift | 1 | Uint256x256Math (upstream) |
| Medium | unused-return | 18 | LBRouter, LBQuoter, LBLens |
| Medium | incorrect-equality | 14 | LBPair, LBRouter (upstream) |
| Medium | divide-before-multiply | 7 | Uint256x256Math (upstream) |
| Medium | reentrancy-no-eth | 4 | LBPair (upstream) |
| Medium | uninitialized-local | 4 | LBPair, BinHelper, LBLens |
| Low | calls-loop, timestamp, shadowing-local, missing-zero-check, reentrancy-benign/events | 162 | mostly LBRouter, LBQuoter, LBLens |

## High

**incorrect-exp: `inverse = (3 * denominator) ^ 2`** (Uint256x256Math.sol:218). This is intended: it is the XOR seed for a Newton–Raphson modular inverse, from Remco Bloemen's `mulDiv`. It is accurate to 4 bits. A false positive.

**incorrect-shift: `sqrtX = 1 << msb >> 1`** (Uint256x256Math.sol:243). An initial guess for the square root, `2^(msb/2)`, written as two shifts. The operand order is correct. A false positive.

**weak-prng: `oracleId % activeSize`** (LBPair.sol:293). Not randomness: it is the index arithmetic of the oracle ring buffer. A false positive.

**reentrancy-balance: the router's `...SupportingFeeOnTransferTokens` swaps** (LBRouter.sol:550, 581, 613). They read a balance, swap through V1 pairs, then read it again. That is how fee-on-transfer swaps are measured, and the result is checked against `amountOutMin`. The router holds no user funds between calls. NOIRVE deploys with no Joe V1 factory, so V1 hops revert. Accepted (upstream design).

## Medium

**reentrancy-no-eth on `LBPair.swap`, `mint`, `burn` and `flashLoan`.** Each is `nonReentrant`. The only "state written after the call" is the guard's own reset (`_nonReentrantAfter`). A false positive.

**incorrect-equality (14).** These are exact-zero checks on amounts and supplies (`amountsLeft == 0`, `supply == 0`, `nextId == 0`) that cannot be gamed by sending tokens, because LB tracks reserves internally, not through `balanceOf`. A false positive.

**divide-before-multiply (7)** in `_getEndOfDivRoundDown`. This is the standard 512-bit `mulDiv`: it divides out powers of two before inverting. Intended.

**unused-return (18).** Tuple destructuring that skips fields it does not need (`(x,,,) = pair.getVariableFeeParameters()`). In `LBLens.getPool` this is deliberate: the lens only needs the fee factors. No impact.

**uninitialized-local (4).** Solidity zero-initialises locals. `LBLens.findPosition`'s counter `n` starts at 0, as intended, and the same holds for the upstream cases (`amountsOut`, `amountXOutFromBin`, `amountYOutFromBin`). A false positive.

## NOIRVE's own files

Every finding in NOIRVE's files (25) is in `LBLens.sol`: 22 calls-loop, 2 unused-return and 1 uninitialized-local, all covered above. `LBLens` is view-only, holds nothing and has no owner. `NoirvePresets.sol` and `NoirToken.sol` have **no findings**.

## Failing upstream tests

`test_MaxLengthOracle` and `testFuzz_revert_IncreaseOracleLength` (`test/Oracle.t.sol`) fail with out-of-gas on Foundry 1.x. The tests grow the oracle to about 65,535 samples in one call, which uses more than 1.04 billion gas. Foundry 1.x caps a test at 2^30 (about 1.07 billion). The failure comes from that cap, not from NOIRVE.

Confirmed: `forge test --match-test test_MaxLengthOracle --gas-limit 9223372036854775807` **passes**, using 9,920,471,086 gas over about 27 minutes.

On-chain, `increaseOracleLength` can be called by anyone, and the caller pays for the new samples. A length this large cannot fit in one block. It can only be grown in steps, which wastes the caller's gas and nobody else's funds.
