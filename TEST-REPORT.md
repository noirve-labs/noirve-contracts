# NOIRVE: test report

Run on 22 December 2026 (UTC) with Foundry 1.10.1 and Slither 0.11.6.

**This is not an audit.** Tests and automated scanners find many bugs, but not all. NOIRVE's own code has not been reviewed by an independent auditor.

## 1. NOIRVE test suites (`test/noirve/`)

`forge test --match-path "test/noirve/*"`: **21 passed, 0 failed.**

| Suite | Tests | What it checks |
| --- | --- | --- |
| `Noirve.t.sol` | 7 | Presets (12 open bin steps, 5% protocol share, fee schedule, fee cap), fee recipient, two-step ownership handover, no hooks manager, permissionless pools on steps 80 and 125, full flow and lens |
| `NoirToken.t.sol` | 6 | Metadata, fixed supply, no mint function, no transfer tax (fuzzed), burn, permit, zero-address guard |
| `NoirveFuzz.t.sol` (fuzz) | 7 × 1,024 runs | See below |
| `NoirveFuzz.t.sol` (invariant) | 2 invariants, 1,024 runs × 500 calls = 512,000 random calls | See below |

### Fuzz properties (random amounts on every NOIRVE bin step)

1. **Add then remove gives nothing extra.** With no trades in between, an LP gets back at most what it deposited, minus rounding dust (≤ 100 wei).
2. **A round-trip swap never makes money.** Swapping there and back always returns less than was put in.
3. **A swap never pays out more than the pool holds**, and the pool stays solvent even when a swap runs out of liquidity.
4. **After trading, every LP can exit.** When the only LP withdraws, no LP reserves are left behind. The fee recipient can collect protocol fees and no more.
5. **Nobody can withdraw someone else's shares**, either from the pair directly or through the router.
6. **The lens never reverts** for any offset, limit or radius.
7. **Every preset stays under the 10% Liquidity Book fee cap** and keeps the 5% protocol share.

### Invariants (random sequences of add, swap and remove by 3 users)

1. **Solvent:** a pair's token balance is always at least its LP reserves plus protocol fees.
2. **Exact accounting:** a pair's token balance always **equals** its LP reserves plus protocol fees. No token is lost or created.

Note found while writing the invariants: protocol fees can be larger than what LPs still hold after they all leave. This is expected. Liquidity Book charges a composition fee when someone adds a lopsided amount to the active bin, and 5% of that fee goes to the protocol. It is not a bug.

## 2. Upstream Liquidity Book suite

The original LFJ test suite passes. The only failure seen earlier, an oracle test, runs out of gas under the default cap and passes with the gas cap lifted (see `SLITHER-TRIAGE.md` and the commit "Audit docs: oracle test passes with the gas cap lifted").

## 3. Slither (static analysis)

`slither . --filter-paths "lib/|test/|script/" --exclude-informational --exclude-optimization`

| Impact | Whole project | In `src/noirve/` |
| --- | --- | --- |
| High | 6 | 0 |
| Medium | 48 | 3 |
| Low | 162 | 22 |

- All 6 High findings are in unchanged upstream LFJ code and were triaged in `SLITHER-TRIAGE.md`. The count is the same as on 17 December 2026.
- All 25 findings in `src/noirve/` are in `LBLens.sol`, a read-only contract with no state, no owner and no funds:
  - `uninitialized-local` (1): a counter that starts at 0 by default. Intended.
  - `unused-return` (2): fee parameters the lens does not need. Intended.
  - `calls-loop` (22): view calls inside loops. A view function cannot change state; the only risk is a call running out of gas on a huge range, which the caller controls with `limit` and `radius`.
- No findings in `NoirvePresets.sol` or `NoirToken.sol`.

## 4. Not done

- Aderyn: it has no Windows build (latest release v0.6.8 ships macOS and Linux only), so it was not run.
- No independent human audit.
- No formal verification of NOIRVE's own files.

## 5. NoirveVault and NoirStockVault (added 25 December 2026, UTC)

`forge test --match-path "test/noirve/NoirveVault.t.sol"`: **21 Vault tests passed, 0 failed** (14 for the Vault, 7 for `$NOIR` / stock pairs and the Stock Vault). The file also re-runs the 7 tests of `Noirve.t.sol` it inherits, so Foundry prints 28.

- **Compounding conserves tokens** (fuzzed, 1,024 runs, any trade size and width): nothing is lost, the price does not move, nobody else is paid.
- **The 10-minute average matches a hand count** (fuzzed, 1,024 runs of 60 random trades each).
- **A pushed price is refused, even from the keeper**, in the same block and one minute later.
- **Price history from before the Vault's own start time is never used.** This gap was found while writing the tests and fixed before the testnet deployment (V-07 in `INTERNAL-REVIEW.md`).
- **On a `$NOIR` / stock pair all `$NOIR` fees are burned and all stock fees reach the Stock Vault** (fuzzed, 1,024 runs), and tokens the Vault holds for other pools are not touched.
- The Stock Vault lets tokens out only after a public 30-day wait, owner only.
- Tokens can leave the Vault only after a public 7-day wait; only the keeper or owner can place or move liquidity; pairs not made by the factory are rejected.

Slither 0.11.6, same command as section 3, on the whole project with the Vault: 6 High (the same upstream ones), 58 Medium, 168 Low. In `NoirveVault.sol`, `NoirStockVault.sol` and `TimelockedExit.sol`: 0 High, 10 Medium, 6 Low, all read by us:

| Finding | Count | Our reading |
| --- | --- | --- |
| `incorrect-equality` (Medium) | 2 | Checks for "nothing to add" and "history not started". Not a balance an attacker gains from matching. |
| `reentrancy-no-eth` (Medium) | 1 | `startHistory` writes after a call to the pair. The pair is checked against the factory first and the function is `nonReentrant`. |
| `uninitialized-local` (Medium) | 1 | A counter that starts at 0. Intended. |
| `unused-return` (Medium) | 6 | Values the Vault does not need. |
| `missing-zero-check` (Low) | 2 | A zero keeper is allowed: it means only the owner can act. |
| `calls-loop` (Low) | 1 | `pull` reads one balance per bin the keeper lists. |
| `timestamp` (Low) | 3 | The exit waits and the 10-minute window. A few seconds of drift does not matter to either. |

This is a self-review, not an audit.
