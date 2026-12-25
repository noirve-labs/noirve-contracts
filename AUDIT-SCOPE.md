# NOIRVE: audit scope

NOIRVE is a bin-based DLMM for Robinhood Chain (chain id 4663). It is a fork of **Liquidity Book v2.2 by LFJ** ([lfj-gg/joe-v2](https://github.com/lfj-gg/joe-v2), MIT) that adds fee presets, a read-only lens, a fee vault, a token and deploy scripts. It is deployed on testnet only. This document is for the auditor.

## 1. What changed from upstream

Upstream base: `lfj-gg/joe-v2` at commit **`24efde2`** ("Add liquidity overflow check during mint and swap").

**No upstream file under `src/` was modified.** You can check this with `git status` against the upstream history. It shows only new files plus the `foundry.toml` change below.

| Path | Status | Lines | What it is |
| --- | --- | --- | --- |
| `src/noirve/NoirvePresets.sol` | new | 86 | Library: 12 bin-step presets, all open, 5% protocol share; adds steps 80 and 125 |
| `src/noirve/LBLens.sol` | new | 167 | Read-only lens: pools, bins and positions in one call. No state, no owner, holds no funds |
| `src/noirve/NoirveVault.sol` | new | 255 | Fee recipient. Puts the protocol share back into the same pools as liquidity; on `$NOIR` / stock pairs burns the `$NOIR` side and sends the stock side to the Stock Vault. **Holds funds**; never swaps, no shares, 7-day public wait on any exit |
| `src/noirve/NoirStockVault.sol` | new | 23 | Holds stock tokens from `$NOIR` pool fees. **Holds funds**; no swaps, no shares, 30-day public wait on any exit |
| `src/noirve/TimelockedExit.sol` | new | 63 | Announce, wait, execute: the only way out of both vaults |
| `src/noirve/NoirToken.sol` | new | 21 | `$NOIR`: fixed-supply OpenZeppelin ERC20 + Permit + Burnable. No owner, no mint after deploy |
| `script/deploy-noirve.s.sol` | new | 143 | Deploys Factory, Pair implementation, Router, Quoter and Lens, sets quote assets and presets, and offers ownership to `NOIRVE_OWNER` |
| `script/deploy-noir-token.s.sol` | new | – | Deploys `NoirToken` |
| `script/deploy-vault.s.sol` | new | – | Deploys `NoirveVault` and makes it the fee recipient; refuses to run on mainnet |
| `script/dev/*` | new | – | Local seeding for anvil only (out of scope) |
| `test/noirve/Noirve.t.sol` | new | – | NOIRVE tests (see section 5) |
| `foundry.toml` | changed | – | `optimizer_runs` 800 → 200 (LBPair exceeded EIP-170 24 KB at 800); adds `allow_internal_expect_revert`, Robinhood RPC endpoints and a `deployments/` write permission |

### Please confirm about the optimizer change

Upstream was built and audited at `optimizer_runs = 800`. NOIRVE builds at **200** so that `LBPair` fits in 24 KB. Bytecode differs from the audited build, but the source does not. Please confirm no behaviour depends on this setting.

## 2. Scope

**In scope**

1. `src/noirve/NoirveVault.sol` (please spend the most time here), `src/noirve/NoirStockVault.sol`, `src/noirve/TimelockedExit.sol`, `src/noirve/NoirvePresets.sol`, `src/noirve/LBLens.sol`, `src/noirve/NoirToken.sol`
2. `script/deploy-noirve.s.sol` and `script/deploy-noir-token.s.sol`: the deployed configuration (constructor arguments, presets, ownership handover)
3. The upstream contracts **as configured by NOIRVE**: `LBFactory`, `LBPair`, `LBRouter`, `LBQuoter` and their libraries. We are asking for a review of the configuration and of the changes, not a full re-audit of Liquidity Book.

**Out of scope:** `script/dev/*`, the website, the Telegram bot and the MCP server. None of these holds a key or custody of funds.

## 3. Deployed configuration

| Setting | Value |
| --- | --- |
| Flash-loan fee | `5e12` (0.0005%) |
| Protocol share | 500 bps (5% of each swap fee) on every preset; LB maximum is 2,500 |
| Quote assets | USDG and WETH (addresses supplied at deploy) |
| Legacy factories and routers (Joe V1, LB V2.0, V2.1) | `address(0)`: a new chain has none |
| Fee recipient | `NoirveVault` once `deploy-vault.s.sol` has run; before that `NOIRVE_FEE_RECIPIENT` |
| Owner | `NOIRVE_OWNER`, offered with `Ownable2Step`; must call `acceptOwnership()` |
| `LB_HOOKS_MANAGER_ROLE` | granted to nobody |

Fee presets. Base fee = `baseFactor × binStep × 1e10` (1e18 = 100%). Maximum variable fee = `(maxVolAcc × binStep)² × variableFeeControl / 100`.

| Bin step | Base fee | Max variable fee | Max total | baseFactor | variableFeeControl | maxVolAcc | filter / decay | reduction |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | 0.02% | 0.02% | 0.04% | 20,000 | 2,000,000 | 100,000 | 10 / 120 | 5,000 |
| 2 | 0.03% | 0.12% | 0.15% | 15,000 | 500,000 | 250,000 | 10 / 120 | 5,000 |
| 5 | 0.04% | 0.27% | 0.31% | 8,000 | 120,000 | 300,000 | 30 / 600 | 5,000 |
| 10 | 0.10% | 0.49% | 0.59% | 10,000 | 40,000 | 350,000 | 30 / 600 | 5,000 |
| 15 | 0.15% | 0.83% | 0.98% | 10,000 | 30,000 | 350,000 | 30 / 600 | 5,000 |
| 20 | 0.20% | 0.98% | 1.18% | 10,000 | 20,000 | 350,000 | 30 / 600 | 5,000 |
| 25 | 0.25% | 1.15% | 1.40% | 10,000 | 15,000 | 350,000 | 30 / 600 | 5,000 |
| 50 | 0.40% | 2.30% | 2.70% | 8,000 | 7,500 | 350,000 | 30 / 600 | 5,000 |
| 80 | 0.64% | 3.92% | 4.56% | 8,000 | 5,000 | 350,000 | 30 / 600 | 5,000 |
| 100 | 0.80% | 4.90% | 5.70% | 8,000 | 4,000 | 350,000 | 30 / 600 | 5,000 |
| 125 | 1.14% | 6.12% | 7.27% | 9,120 | 3,200 | 350,000 | 30 / 600 | 5,000 |
| 200 | 2.50% | 7.35% | **9.85%** | 12,500 | 1,500 | 350,000 | 30 / 600 | 5,000 |

Every preset stays under LBPair's `_MAX_TOTAL_FEE` of 10%. Step 200 is the closest at 9.85%.

## 4. Trust model and admin powers

Only the provider (or an operator the provider approved) can burn an LP position's shares. Nobody else can withdraw a provider's liquidity. The factory owner can still change things:

| Power | Function | Effect | Limit |
| --- | --- | --- | --- |
| Change a pool's fees | `setFeesParametersOnPair` | Raises or lowers base and variable fee and protocol share on a live pool | Total ≤ 10%; protocol share ≤ 25% |
| Grant the hooks role | AccessControl `grantRole(LB_HOOKS_MANAGER_ROLE)` | The grantee can attach hooks that run before and after swap, mint, burn and flash loan. **A faulty or hostile hook can revert `burn` and freeze withdrawals in that pool.** | The owner holds `DEFAULT_ADMIN_ROLE`, which cannot be granted to anyone else |
| Ignore a pool for routing | `setLBPairIgnored` | The router and quoter skip it; the pool still works directly | – |
| Presets and quote assets | `setPreset`, `setPresetOpenState`, `removePreset`, `add`/`removeQuoteAsset` | Affect pools created later | – |
| New pair implementation | `setLBPairImplementation` | Used by pairs created later; existing pairs are immutable clones | – |
| Fee recipient and flash-loan fee | `setFeeRecipient`, `setFlashLoanFee` | Where the protocol share goes; flash-loan fee | Flash-loan fee ≤ 10% |
| Force decay | `forceDecay` | Resets a pool's volatility reference | – |

**NOIRVE's operating commitments,** which we ask you to check against the deployed state:

1. The owner is a multisig behind a timelock. The deployer EOA keeps no role.
2. `LB_HOOKS_MANAGER_ROLE` stays ungranted. NOIRVE ships no hooks. If one is ever added, it gets its own audit and a timelock.
3. Protocol share stays at 5%. Any change is announced before the timelock executes.

## 5. Tests

```
forge test                                # full suite
forge test --match-path "test/noirve/*"   # NOIRVE only
```

| Suite | Result |
| --- | --- |
| `test/noirve/Noirve.t.sol` | 7/7 pass: presets open with 5% share, base fees match the schedule, maximum fee under 10%, fee recipient and quote assets, anyone can create pools on steps 80/125, a full flow (create, add, swap, protocol fees, lens), and an ownership handover that leaves no hooks manager |
| `test/noirve/NoirveVault.t.sol` | 21/21 pass (3 fuzzed): burn and stock routing, the 30-day exit, collect, compound, pull, the 10-minute average check, a pushed price, bad inputs, the 7-day exit, two-step ownership, token conservation |
| `test/noirve/NoirToken.t.sol` | 6/6 pass: metadata, no mint function, no transfer tax (fuzzed), burn, permit, zero-recipient revert |
| Full suite | 329/331 pass on Foundry 1.10.1. The 2 failures (`test_MaxLengthOracle`, `testFuzz_revert_IncreaseOracleLength`) run out of gas: growing the oracle to ~65k samples in one call needs over 2^30 gas, which is Foundry 1.x's default per-test limit. With the limit lifted, `test_MaxLengthOracle` passes (9.92 billion gas). See `SLITHER-TRIAGE.md`. |

## 6. Static analysis

Slither 0.11.6 (`--exclude-informational`, filtering `lib/`, `test/` and `script/`) reported 215 results before the Vault was added; every High and Medium of that run is triaged in [`SLITHER-TRIAGE.md`](SLITHER-TRIAGE.md). The later run that includes the Vault is in [`TEST-REPORT.md`](TEST-REPORT.md), section 5. None points to a defect in NOIRVE's code.

## 7. Known points to look at

- **Vault keeper trust.** `compound` only runs while the active bin is within 5 bins of its own 10-minute average, taken from the pair's oracle. Can a keeper, or someone trading against the Vault, still profit from a thin pool? Is the per-pair start time (`startHistory`) enough against a freshly switched-on oracle? See V-01 to V-11 in [`INTERNAL-REVIEW.md`](INTERNAL-REVIEW.md).
- **Vault and the factory owner.** `setFeeRecipient` can point future fees elsewhere at once. The 7-day wait covers only what the Vault already holds.
- **Permissionless pools with look-alike tokens.** Every preset is open, so anyone can create `FAKE-NVDA/USDG`. The contracts cannot prevent this. The app should show a verified token list and mark unknown tokens.
- **Stock tokens.** Their markets close and gap. Prices can jump across many bins when trading reopens, and the variable fee caps at the preset maximum.
- **Lens gas.** `findPosition` and `getBinsAround` loop over `2 × radius + 1` bins. They are view functions, so a large radius only costs the caller's RPC gas.
- **Token.** `NoirToken` mints its whole supply to one address. Distribution (vesting, liquidity) is off-chain policy, not code.

## 8. Build

```
git clone --recurse-submodules <repo>
cd CONTRACTS/noirve-lb
forge build        # solc 0.8.20, evm paris, optimizer 200 runs
```

Contact: via the GitHub repository's security advisories (see `SECURITY.md` at the repo root).
