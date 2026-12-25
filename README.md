# NOIRVE contracts

Liquidity, bin by bin. NOIRVE is a DLMM (bin-based liquidity) for stock tokens on Robinhood Chain.

> **Status: BETA on testnet. Not audited.** NOIRVE's own changes have only had an internal self-review ([INTERNAL-REVIEW.md](INTERNAL-REVIEW.md)). Do not use real funds.

- Site: https://noirve.xyz · App (testnet): https://noirve.xyz/app.html?chain=testnet
- X: https://x.com/noirvexyz · Telegram: [group](https://t.me/noirvechat), [news](https://t.me/noirvexyz)

## What this is

A fork of [LFJ Liquidity Book v2.2](https://github.com/lfj-gg/joe-v2) (MIT). The LB core in `src/` is unchanged from upstream commit `24efde2`; see [README-LFJ.md](README-LFJ.md) for how Liquidity Book works.

NOIRVE adds:

| File | What it does |
|---|---|
| `src/noirve/NoirvePresets.sol` | 12 open bin-step presets, 5% protocol share, adds bin steps 80 and 125 |
| `src/noirve/LBLens.sol` | Read-only lens so the app loads pools, bins and positions in one call |
| `src/noirve/NoirveVault.sol` | Receives the 5% protocol fee share and puts it back into the same pools as liquidity. On `$NOIR` / stock pairs it burns the `$NOIR` side and keeps the stock side. Testnet only, not audited |
| `src/noirve/NoirStockVault.sol`, `src/noirve/TimelockedExit.sol` | Holds those stock tokens; they can leave only after a public 30-day wait. Pays nobody. Testnet only, not audited |
| `src/noirve/NoirToken.sol` | Plain fixed-supply ERC20 (not used if $NOIR launches on a launchpad) |
| `script/deploy-noirve.s.sol` | Deploy script; never reads a private key, you sign with your own keystore |
| `script/testnet/TestnetSeed.s.sol` | One-command testnet deploy with test tokens and 7 pools |
| `script/deploy-vault.s.sol`, `script/testnet/TestnetAll.s.sol` | Vault deploy; full testnet deploy including the Vault |
| `script/testnet/TestnetStockVault.s.sol` | Adds the `$NOIR` / stock loop to a testnet deployment |
| `test/noirve/*` | Unit, fuzz and invariant tests |

## Testnet deployment (Robinhood Chain testnet, chain 46630)

| Contract | Address |
|---|---|
| LBFactory | `0xF61EdA3EA551EdD00F9D95b5178f05c031eB10bA` |
| LBRouter | `0x8409a1ccadE3B959B6287EAcB889c6C081B5cB02` |
| LBQuoter | `0xe4215948750788b09bD1de38B83f2888aac64CB8` |
| LBLens | `0x003DfECB55b360ad85e6fd85b078dB7A9C091f2E` |
| NoirveVault | `0xEb41C074480FC11033Ffc7E23F80fAF3dcdC1397` |
| NoirStockVault | `0x51823feD3026D805533D20AE1f36D7Fe9AD116be` |

Full list, including test tokens: [deployments/testnet.json](deployments/testnet.json). There is no mainnet deployment.

## Build and test

```sh
git clone --recurse-submodules https://github.com/noirve-labs/noirve-contracts
cd noirve-contracts
forge build
forge test --match-path "test/noirve/*"    # 48 tests: unit, fuzz, invariants
forge test                                  # full upstream suite
```

## Security

- Internal review: [INTERNAL-REVIEW.md](INTERNAL-REVIEW.md) · Audit scope: [AUDIT-SCOPE.md](AUDIT-SCOPE.md) · Slither triage: [SLITHER-TRIAGE.md](SLITHER-TRIAGE.md) · Tests: [TEST-REPORT.md](TEST-REPORT.md)
- Found a bug? Open a GitHub issue for non-sensitive reports, or DM [@noirvexyz](https://x.com/noirvexyz) for sensitive ones. Admins never DM first and never ask for seed phrases.

## License

MIT. Original Liquidity Book code © LFJ (Trader Joe). See [LICENSE](LICENSE).
