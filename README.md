# NOIRVE contracts

Liquidity, bin by bin. NOIRVE is a DLMM (bin-based liquidity) for stock tokens on Robinhood Chain.

> **Status: BETA on testnet. Not audited.** NOIRVE's own changes have only had an internal self-review ([INTERNAL-REVIEW.md](INTERNAL-REVIEW.md)). Do not use real funds.

- Site: https://noirve.xyz · App (testnet): https://noirve.xyz/app.html?chain=testnet
- X: https://x.com/noirvexyz · Telegram: https://t.me/noirvexyz

## What this is

A fork of [LFJ Liquidity Book v2.2](https://github.com/lfj-gg/joe-v2) (MIT). The LB core in `src/` is unchanged from upstream commit `24efde2`; see [README-LFJ.md](README-LFJ.md) for how Liquidity Book works.

NOIRVE adds:

| File | What it does |
|---|---|
| `src/noirve/NoirvePresets.sol` | 12 open bin-step presets, 5% protocol share, adds bin steps 80 and 125 |
| `src/noirve/LBLens.sol` | Read-only lens so the app loads pools, bins and positions in one call |
| `src/noirve/NoirToken.sol` | Plain fixed-supply ERC20 (not used if $NOIR launches on a launchpad) |
| `script/deploy-noirve.s.sol` | Deploy script; never reads a private key, you sign with your own keystore |
| `script/testnet/TestnetSeed.s.sol` | One-command testnet deploy with test tokens and 7 pools |
| `test/noirve/*` | Unit, fuzz and invariant tests |

## Testnet deployment (Robinhood Chain testnet, chain 46630)

| Contract | Address |
|---|---|
| LBFactory | `0x7128f1526a23914CC1Bdc750d8817e6904A84EE2` |
| LBRouter | `0x8da91457bFb832248cE52Fb6e79186B61bF5e1a5` |
| LBQuoter | `0x29F98297d47366A9660e7a9f9D3e28C40753Cf5e` |
| LBLens | `0x902e17a75132641b648f42A1a0e1E8583bE8EDa8` |

Full list, including test tokens: [deployments/testnet.json](deployments/testnet.json). There is no mainnet deployment.

## Build and test

```sh
git clone --recurse-submodules https://github.com/noirve-labs/noirve-contracts
cd noirve-contracts
forge build
forge test --match-path "test/noirve/*"    # 21 tests: unit, fuzz, invariants
forge test                                  # full upstream suite
```

## Security

- Internal review: [INTERNAL-REVIEW.md](INTERNAL-REVIEW.md) · Audit scope: [AUDIT-SCOPE.md](AUDIT-SCOPE.md) · Slither triage: [SLITHER-TRIAGE.md](SLITHER-TRIAGE.md) · Tests: [TEST-REPORT.md](TEST-REPORT.md)
- Found a bug? Open a GitHub issue for non-sensitive reports, or DM [@noirvexyz](https://x.com/noirvexyz) for sensitive ones. Admins never DM first and never ask for seed phrases.

## License

MIT. Original Liquidity Book code © LFJ (Trader Joe). See [LICENSE](LICENSE).
