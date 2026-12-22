# NexaFi

**Borrow against tokenised shares without selling them.**

NexaFi is a Tanzania-focused decentralised finance (DeFi) lending prototype. Users can supply mock Tanzanian shillings (nTZS) to a lending pool, or deposit mock CRDB and NMB share tokens as collateral to borrow nTZS.

> **Prototype only:** This project uses mock tokens and administrator-set demo prices. It is not connected to real CRDB or NMB shares, has no real TZS backing, has not been externally audited, and must not be used with real funds. The project is built for Base Sepolia only and is not deployed until you run the deploy script.

## How it works

- **Lenders** supply nTZS and receive cTSH, a transferable receipt token representing their pool share.
- **Borrowers** deposit tCRDB or tNMB as collateral and borrow nTZS against it.
- **Interest** accrues on outstanding loan principal. Borrowers repay interest before principal.
- **Liquidators** can repay an unhealthy loan and receive collateral with a bonus; an additional collateral allocation is set aside for insurance.
- **Testers** can claim mock tokens from the testnet faucet when using a configured deployment.

## Main prototype rules

| Rule | Setting |
|---|---:|
| Maximum initial borrowing | 60% of collateral value |
| Early warning in dashboard | 70% of collateral value |
| Liquidation threshold | Debt above 75% of collateral value |
| Borrowing pause | 90% pool utilisation |
| Origination fee | 2% of the amount borrowed |
| Open loans | One per user; repay in full before borrowing again |
| Liquidator bonus | 5% collateral value |
| Additional liquidation insurance allocation | 3% collateral value |
| Interest paid out | 75% lenders / 20% reserve / 5% insurance |

The borrow rate changes with pool utilisation: it starts at 7% per year, reaches 15% at 80% utilisation, 20% at 85% and 30% at 90%. Interest is calculated as simple interest and accrues continuously.

## Technology

- Solidity `0.8.24`
- Foundry for contracts, deployment scripts and tests
- OpenZeppelin Contracts `5.7.0` plus OpenZeppelin Contracts Upgradeable `5.7.0` (the same version, used for `OwnableUpgradeable`)
- Upgradeable contracts: the pool, collateral manager and price oracle are UUPS proxies (ERC1967)
- JavaScript frontend using ethers.js v6
- Base Sepolia (`84532`) deployment script

## Deploy to Base Sepolia

### Requirements

Install [Foundry](https://book.getfoundry.sh/getting-started/installation) and Node.js 18 or newer. You also need a wallet that holds Base Sepolia test ETH (use a faucet).

### Install dependencies

From the project root:

```bash
npm run setup
```

**Full step-by-step guide (local testing, first deployment, upgrades): see [GUIDE.md](GUIDE.md).**

### Upgradeable contracts

`LendingPool`, `CollateralManager` and `PriceOracle` are deployed as UUPS proxies. The proxy address never changes, and all balances, loans and settings stay in the proxy, so the logic can be replaced later without losing anything. `deployments.json` lists the proxy addresses (`pool`, `collateralManager`, `oracle`, which the app uses) and, for information, the logic addresses (`...Implementation`).

- Only the owner (the deployer, the demo admin) can upgrade. On a real network, hand ownership to a multisig with a timelock.
- When writing a new version, only add new state variables at the END of the existing list. Never delete, reorder or change the type of an existing one.
- Upgrade one contract with `TARGET=pool forge script script/Upgrade.s.sol --rpc-url base_sepolia --broadcast --account nexafi-deployer` (`TARGET` is `pool`, `collateralManager` or `oracle`).
- `CTSH` (the receipt token) and the mock tokens are not upgradeable.

If the upgradeable library is missing, install it once: `forge install OpenZeppelin/openzeppelin-contracts-upgradeable@v5.7.0`.

### Deploy the contracts

Import a deployer key into Foundry's keystore (the key is never stored in the project), then run the script:

```bash
cast wallet import nexafi-deployer --interactive
forge script script/DeployBaseSepolia.s.sol --rpc-url base_sepolia --broadcast --account nexafi-deployer
```

The deployer becomes the demo admin: it owns the demo price feed and seeds the pool with starting liquidity. The script writes `public/deployments.json` and `public/network.json`. Commit both files so the hosted site points at the new contracts.

### Host the frontend

`public/` is a static site and can be served from any static host (GitHub Pages, Netlify, Vercel, Cloudflare Pages). To preview it on your computer:

```bash
node public/server.js
```

Then open [http://localhost:4000](http://localhost:4000) and connect a wallet on Base Sepolia. For heavier use, set a dedicated RPC URL in `public/network.json` instead of the public one.

## Tests

Run the Solidity test suite from the project root:

```bash
forge test -vvv
```

A successful test run should be confirmed in your own environment or CI; the presence of test files does not mean they have passed.

## Testnet status

The deployment script is included, but `public/deployments.json` holds no addresses until you deploy. Do not treat the app as a live testnet deployment until the contracts are deployed, the addresses are committed and the complete user flow has been checked with a second wallet.

## Project structure

```text
src/       Smart contracts
script/    Local and Base Sepolia deploy scripts, and the upgrade script
scripts/   Storage-layout safety check for upgrades
layouts/   Saved storage layouts (created by `npm run layout:save`)
GUIDE.md   Step by step: test locally, deploy, upgrade
test/      Foundry tests
public/    Web frontend and a small preview server
```

## Important limitations

- nTZS, tCRDB and tNMB are mock tokens with no real-world backing or redemption rights.
- CRDB and NMB share prices are demo prices controlled by an administrator, not live market prices.
- The prototype has not been externally audited or approved by a regulator.
- Smart-contract, oracle, liquidity, liquidation and operational risks remain.
- Do not deposit real money, real tokens or assets into this prototype.

NexaFi is a technical demonstration of asset-backed lending concepts, not a live financial product or investment offer.
