# NOIRVE internal security review

**This is not an audit.** It is a self-review written by the NOIRVE team. No independent firm has reviewed this code. Do not treat NOIRVE as audited until an independent report is published and linked here.

Date: 22 Dec 2026 (UTC) · Commit reviewed: current `main` · Network: Robinhood Chain testnet (46630)

## 1. Scope

NOIRVE is a fork of LFJ Liquidity Book v2.2 (MIT). The upstream core (`src/LBPair.sol`, `src/LBFactory.sol`, `src/LBRouter.sol`, `src/LBQuoter.sol`, `src/libraries/*`) is **byte-for-byte unchanged** from LFJ commit `24efde2`. This review covers only the code NOIRVE added:

| File | Lines | Holds funds | Notes |
|---|---|---|---|
| `src/noirve/NoirvePresets.sol` | 86 | no | fee presets used at deploy time |
| `src/noirve/LBLens.sol` | 167 | no | read-only helper, no state changes |
| `src/noirve/NoirToken.sol` | 21 | no | plain ERC20, **not used if $NOIR launches on a launchpad** |
| `script/deploy-noirve.s.sol` | 144 | no | deployment and configuration |
| `script/testnet/*` | 227 | no | testnet seeding only |

Out of scope: the upstream LB core (see LFJ's own audits), the website, the Telegram bot and the MCP server (all non-custodial; they never hold keys).

## 2. Method

- Manual line-by-line review of every in-scope file.
- Fee math checked by hand for all 12 presets (table below).
- Foundry tests: 21/21 NOIRVE tests pass, including 7 fuzz tests and 2 invariants (1,024 runs × 512,000 calls, 0 reverts). Full suite 311/312; the single failure is an upstream oracle test that exceeds Foundry 1.x's per-test gas cap, not a logic failure.
- Slither: 6 High findings, all in unchanged upstream code and triaged in `SLITHER-TRIAGE.md`; 25 Low/Medium only in the read-only `LBLens`.

## 3. Fee preset check

Base fee = baseFactor × binStep / 1e8. Max variable fee = (maxVolAcc × binStep)² × variableFeeControl / 100 / 1e18. LB hard cap is 10%.

| Bin step | Base fee | Max variable | Max total | Under 10% cap |
|---|---|---|---|---|
| 1 | 0.02% | 0.02% | 0.04% | yes |
| 2 | 0.03% | 0.12% | 0.15% | yes |
| 5 | 0.04% | 0.27% | 0.31% | yes |
| 10 | 0.10% | 0.49% | 0.59% | yes |
| 15 | 0.15% | 0.83% | 0.98% | yes |
| 20 | 0.20% | 0.98% | 1.18% | yes |
| 25 | 0.25% | 1.15% | 1.40% | yes |
| 50 | 0.40% | 2.30% | 2.70% | yes |
| 80 | 0.64% | 3.92% | 4.56% | yes |
| 100 | 0.80% | 4.90% | 5.70% | yes |
| 125 | 1.14% | 6.12% | 7.27% | yes |
| 200 | 2.50% | 7.35% | 9.85% | yes (close) |

Protocol share is 5% of the swap fee on every preset (upstream max is 25%).

## 4. Findings

| ID | Severity | Title | Status |
|---|---|---|---|
| M-01 | Medium | Single-key factory owner | Open: must fix before mainnet |
| L-01 | Low | Owner can change fees on live pools | Acknowledged (upstream design) |
| L-02 | Low | Open presets allow any token pair, including unsupported tokens | Mitigate in app |
| L-03 | Low | Bin step 200 can charge up to 9.85% in volatile markets | Disclose in app |
| I-01 | Info | `LBLens` loops are unbounded by caller input | Acknowledged |
| I-02 | Info | Deploy script writes token name/symbol into JSON without escaping | Acknowledged |
| I-03 | Info | `NoirToken.sol` is unused when $NOIR launches on a launchpad | Documented |

### M-01: Single-key factory owner
The factory owner is the deployer EOA on testnet. The owner can: change fee parameters on any pair (up to the 10% cap), raise the protocol share up to 25%, change the fee recipient and the flash-loan fee (max 10%), mark pairs ignored for routing, add/remove quote assets, open/close/remove presets, replace the pair implementation for **new** pairs, and grant `LB_HOOKS_MANAGER_ROLE`. A hooks contract could block burns on a pair (see `test_OwnershipHandoverAndNoHooksManager`, which confirms the role is never granted at deploy).
The owner **cannot** move LP funds, mint LP shares or upgrade existing pairs.
**Fix before mainnet:** set `NOIRVE_OWNER` to a multisig (e.g. Safe 2-of-3 with independent signers), accept ownership from it, and publish the address. Consider a timelock on fee changes.

### L-01: Owner can change fees on live pools
`setFeesParametersOnPair` lets the owner change fees on existing pools. This is upstream behaviour. LPs and traders should know fees are not frozen. Mitigation: multisig + public announcement before any change.

### L-02: Open presets allow any token pair
All presets are open, so anyone can create a pool with any ERC20, including fee-on-transfer, rebasing or malicious tokens that LB does not support, and scam pools that copy a stock ticker. Funds in other pools are not at risk, but users can be misled. Mitigation: the app should show only an allowlist (official Robinhood stock tokens, USDG, WETH) by default and label everything else "unverified".

### L-03: High maximum fee on bin step 200
Under maximum volatility a swap on a bin-step-200 pool can pay 9.85%. Mitigation: show the live fee (already returned by `LBLens.getPool`) before every swap.

### I-01: Unbounded lens loops
`getBinsAround`, `findPosition` and `getPools` loop over a caller-chosen range. They are `view` only, so the worst case is an RPC timeout for that caller. No funds or state affected.

### I-02: Unescaped JSON in deploy script
`_writeAppConfig` concatenates token `name()`/`symbol()` into JSON. A quote asset with `"` in its name would produce invalid JSON. Quote assets are chosen by the deployer, so impact is limited to a broken app config.

### I-03: NoirToken unused on a launchpad
If $NOIR launches on a launchpad (e.g. Pons), the launchpad deploys its own token contract and `NoirToken.sol` is not used. The official CA is whatever the launchpad deploys; it must be posted only on x.com/noirvexyz and noirve.xyz.

## 5. Before mainnet checklist

- [ ] Independent audit of NOIRVE's changes and deploy configuration (free/low-cost options: a public contest, audit grants, or ecosystem programs).
- [ ] Factory owner = published multisig (M-01).
- [ ] App token allowlist + "unverified" label (L-02).
- [ ] Live fee shown before swaps (L-03).
- [ ] Bug bounty with a published contact.
- [ ] Mainnet deploy dry-run on a fork, then the same command with `--broadcast`.

## 6. Disclaimer

This document is a self-review by the developers and is provided for transparency only. It is not a security guarantee and is not an audit. Smart contracts can have bugs that tests and reviews do not find. Testnet only; do not use real funds.

## NoirveVault (added 25 Dec 2026, self-review, NOT an audit)

`src/noirve/NoirveVault.sol` receives the 5% protocol share as the factory's fee recipient and mints it
back into the same pair. `$NOIR` / stock pairs are the exception: their `$NOIR` fees go to `0x…dEaD` and their
stock fees to `src/noirve/NoirStockVault.sol`. 21 tests in `test/noirve/NoirveVault.t.sol`, three of them fuzzed. Deployed on testnet only.

Known limits, for the auditor:

- V-01 (trust, narrowed): the keeper chooses when and where to place liquidity. A stolen keeper key could
  move the price of a thin pool, compound at that price and trade against it. `compound` now refuses unless
  the active bin is within 5 bins of its own 10-minute average from the pair's oracle. What is left: someone
  who holds a thin pool's price away from the market for about 10 minutes, or who works inside the 5 bins.
  The key cannot send tokens out directly.
- V-07 (found while testing V-01, fixed): a freshly switched-on oracle fills the time before its first
  sample with the bin it saw first, so pushing the price first and switching the oracle on after would have
  passed the check. The vault now keeps its own start time per pair (`startHistory`, anyone, once) and only
  uses time after it. `compound` therefore works 10 minutes after `startHistory`.
- V-02 (trust): the owner can take everything out after a 7-day public wait. Use a multisig.
- V-03: `EXIT_DELAY` covers what the vault holds. It does not stop the factory owner from pointing future
  fees somewhere else with `setFeeRecipient`, which takes effect at once.
- V-04: the balance is shared. USDG collected from one pool can be placed in another; the keeper limits
  this with `maxX` and `maxY`. Rounding dust stays in the vault.
- V-05: stock tokens can be paused or restricted by their issuer. `collect`, `compound` and `pull` then
  revert for that pair until it is lifted.
- V-06: positions lose value when prices move. Nothing in the contract protects the vault from that.
- V-08 (trust): the owner can take stock tokens out of the Stock Vault after a 30-day public wait. That door
  exists because an issuer can migrate or restrict a stock token. Use a multisig.
- V-09: `setNoir` works once and `addNoirPair` cannot be undone. A wrong address there needs a new vault.
- V-10: burning means sending to `0x…dEaD`. `totalSupply()` does not go down; subtract that balance.
- V-11: liquidity placed before a pair was marked with `addNoirPair` stays placed. After `pull` its tokens go
  back to the shared balance, not through the burn.
