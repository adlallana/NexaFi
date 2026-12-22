# NexaFi: test locally, deploy, upgrade

This guide covers the whole life of the contracts: rehearse on your own computer first, deploy to Base Sepolia, and later upgrade the testnet contracts with changes you have already tested.

## The idea in one picture

```
 your computer                                   GitHub  ──►  Render (same repo, same site)
 ┌──────────────────────────┐                    ┌──────────────────────────────┐
 │ LOCAL copy (Anvil)       │   when happy       │ public/deployments.json      │
 │ private, resets, free    │ ─────────────────► │ Base Sepolia proxy addresses │
 │ public/local/ (git-ignored)                   │ (the hosted site reads this) │
 └──────────────────────────┘                    └──────────────────────────────┘
```

- **Local copy:** a private chain (Anvil) on your computer. Same contracts, same deploy steps, same app, but nothing is public and nothing you do can touch the testnet. Its addresses go to `public/local/`, which git ignores, so Render never sees them.
- **Testnet copy:** Base Sepolia. Its addresses are in `public/deployments.json`, which is committed. The hosted site reads that file.
- **Same repo, same Render service.** You do not create anything new on GitHub or Render. Render keeps redeploying the static site from the `main` branch with publish directory `public`.
- **Upgradeable:** the pool, collateral manager and oracle are proxies. Their addresses stay the same forever. An upgrade swaps the code behind the proxy and keeps every balance.

## 0. Before you start (one time)

You need: Git, Node.js 18+, and Foundry (`forge`, `cast`, `anvil`). You also need your keystore key (`nexafi-deployer`) and some Base Sepolia test ETH for the testnet steps.

From the project folder:

```bash
# 1. Get the new files (copy the zip contents over your project, keep your own .git folder)

# 2. Install the upgradeable OpenZeppelin library, same version as the other OpenZeppelin library (5.7.0)
forge install OpenZeppelin/openzeppelin-contracts-upgradeable@v5.7.0

# 3. JavaScript dependencies
npm install

# 4. Format, build, test
forge fmt
forge build --sizes
forge test
```

All of `forge build` and `forge test` must pass before going on. `forge build --sizes` also shows that each contract is under the 24,576 byte limit.

## 1. Run the local copy

Open two terminals in the project folder.

**Terminal 1: start the private chain** and leave it running:

```bash
anvil --state anvil-state.json
```

Anvil prints 10 test accounts and their private keys. These keys are public test keys that everyone knows. Use them only on this local chain, never on a real network. `--state anvil-state.json` saves the chain when you stop Anvil and reloads it next time, so your local loans and balances survive a restart (the file is git-ignored).

**Terminal 2: deploy the local copy** (use the "Available Accounts (0)" address that Anvil printed; Anvil accounts are unlocked, so no private key is needed):

```bash
forge script script/DeployLocal.s.sol --rpc-url local --broadcast --unlocked --sender <Anvil Account 0 address>
```

This runs exactly the same steps as the testnet deploy. It writes `public/local/deployments.json` and `public/local/network.json`.

**Start the app on the local copy:**

```bash
npm run start:local
```

Open http://localhost:4000. The header says "Local". In MetaMask:
1. Let the app add the "Local Anvil" network (chain 31337, `http://127.0.0.1:8545`) when it asks.
2. Import another Anvil account (for example Account 1's private key) so the wallet has local ETH for gas.
3. Press the faucet button to receive test nTZS, tCRDB and tNMB, then test: supply, deposit collateral, borrow, repay.

If MetaMask shows "nonce too high" or odd transaction errors after you reset or restart Anvil without `--state`, open MetaMask, Settings, Advanced, "Clear activity tab data" (this only clears local history).

Useful local tricks:

```bash
# move time forward 30 days, to see interest build up
cast rpc evm_increaseTime 2592000 --rpc-url local && cast rpc evm_mine --rpc-url local
```

## 2. First deployment to Base Sepolia

Do this once. Treat it as a new project: new addresses, an empty pool.

1. Commit the new code: `git add . && git commit -m "Upgradeable contracts" `
2. Deploy:
   ```bash
   forge script script/DeployBaseSepolia.s.sol --rpc-url base_sepolia --broadcast --account nexafi-deployer
   ```
   It rewrites `public/deployments.json` with the new proxy addresses. It does not touch `public/network.json` if it already exists, so your custom `rpcUrl` stays.
3. Check `public/deployments.json`: `pool`, `collateralManager` and `oracle` are the proxy addresses. The `...Implementation` entries are the logic contracts.
4. Verify the contracts on Basescan, so people can read the code. Details are in section 2a below.
5. Save the storage layout baseline, which the upgrade safety check compares against later:
   ```bash
   npm run layout:save
   ```
6. Commit and push, which updates the hosted site:
   ```bash
   git add public/deployments.json layouts
   git commit -m "Deploy upgradeable contracts to Base Sepolia"
   git push
   ```
7. Render redeploys by itself. Open the Render dashboard and wait for "Live". If it does not start, use "Manual Deploy", then "Deploy latest commit". Hard-refresh the site and test with a second wallet.

### 2a. Verifying the contracts on Basescan

**What you need**
- A free Etherscan account and an API key from https://etherscan.io/apis (one v2 key works for Base Sepolia).
- The project folder open in the terminal, and `public/deployments.json` written by the deploy.
- The code in your folder must be exactly what was deployed. If you edit a contract after deploying, verification fails with a bytecode mismatch.

**Step 1: set the key** (typed hidden, so it is not saved in your shell history)

```bash
read -s ETHERSCAN_API_KEY; export ETHERSCAN_API_KEY
```

Paste the key, press Enter (nothing shows), then define a small helper that reads an address from `deployments.json`:

```bash
a() { node -p "require('./public/deployments.json').$1"; }
```

**Step 2: the three logic contracts** (no constructor arguments)

```bash
forge verify-contract $(a poolImplementation) src/LendingPool.sol:LendingPool --chain base-sepolia --etherscan-api-key $ETHERSCAN_API_KEY --watch
forge verify-contract $(a collateralManagerImplementation) src/CollateralManager.sol:CollateralManager --chain base-sepolia --etherscan-api-key $ETHERSCAN_API_KEY --watch
forge verify-contract $(a oracleImplementation) src/PriceOracle.sol:PriceOracle --chain base-sepolia --etherscan-api-key $ETHERSCAN_API_KEY --watch
```

**Step 3: the receipt token**

```bash
forge verify-contract $(a ctsh) src/CTSH.sol:CTSH --chain base-sepolia --etherscan-api-key $ETHERSCAN_API_KEY --watch
```

**Step 4: the three proxies.** Easiest: open each proxy address on https://sepolia.basescan.org (`pool`, `collateralManager`, `oracle`). Basescan usually detects the proxy by itself. If not, use Contract, More Options, "Is this a proxy?", Verify. Then "Read as Proxy" and "Write as Proxy" appear.

To verify the proxies by command instead, you need the constructor data each proxy was created with. `DEPLOYER` is your deployer wallet address (the one you deployed from):

```bash
DEPLOYER=<your deployer address>
PROXY=lib/openzeppelin-contracts/contracts/proxy/ERC1967/ERC1967Proxy.sol:ERC1967Proxy

ORACLE_INIT=$(cast calldata "initialize(address)" $DEPLOYER)
forge verify-contract $(a oracle) $PROXY --chain base-sepolia --etherscan-api-key $ETHERSCAN_API_KEY --constructor-args $(cast abi-encode "constructor(address,bytes)" $(a oracleImplementation) $ORACLE_INIT) --watch

CM_INIT=$(cast calldata "initialize(address,address,address,address)" $DEPLOYER $(a oracle) $(a crdb) $(a nmb))
forge verify-contract $(a collateralManager) $PROXY --chain base-sepolia --etherscan-api-key $ETHERSCAN_API_KEY --constructor-args $(cast abi-encode "constructor(address,bytes)" $(a collateralManagerImplementation) $CM_INIT) --watch

POOL_INIT=$(cast calldata "initialize(address,address,address,address)" $DEPLOYER $(a ntzs) $(a ctsh) $(a collateralManager))
forge verify-contract $(a pool) $PROXY --chain base-sepolia --etherscan-api-key $ETHERSCAN_API_KEY --constructor-args $(cast abi-encode "constructor(address,bytes)" $(a poolImplementation) $POOL_INIT) --watch
```

**Step 5 (optional): the mock tokens and the faucet** (these take constructor arguments)

```bash
forge verify-contract $(a ntzs) src/MockERC20.sol:MockERC20 --chain base-sepolia --etherscan-api-key $ETHERSCAN_API_KEY --constructor-args $(cast abi-encode "constructor(string,string)" "nTZS" "nTZS") --watch
forge verify-contract $(a crdb) src/MockERC20.sol:MockERC20 --chain base-sepolia --etherscan-api-key $ETHERSCAN_API_KEY --constructor-args $(cast abi-encode "constructor(string,string)" "Mock CRDB share" "tCRDB") --watch
forge verify-contract $(a nmb) src/MockERC20.sol:MockERC20 --chain base-sepolia --etherscan-api-key $ETHERSCAN_API_KEY --constructor-args $(cast abi-encode "constructor(string,string)" "Mock NMB share" "tNMB") --watch
forge verify-contract $(a faucet) src/TestnetFaucet.sol:TestnetFaucet --chain base-sepolia --etherscan-api-key $ETHERSCAN_API_KEY --constructor-args $(cast abi-encode "constructor(address)" $DEPLOYER) --watch
```

**What success looks like:** each command ends with "Pass - Verified". "Already verified" is also fine. On Basescan, the Contract tab then shows a green tick and the source code.

**If it fails:** "bytecode does not match" means the code in your folder differs from what was deployed. "Invalid API key" means the key is wrong or not set (run Step 1 again). Wait a minute and retry if Basescan says the contract is not found yet.

## 3. Making an upgrade (the loop you will repeat)

### A. Change the code and the tests

Edit the contract in `src/`, and update or add tests in `test/`.

**Rules for upgradeable contracts** (breaking these corrupts the stored data):
- Add new state variables only at the END of the existing list.
- Never delete, reorder, rename or change the type of an existing variable.
- Do not add a constructor that does anything. Setup code goes in `initialize` (first version) or in a new `reinitializer(2)` function (later versions).
- Do not use `selfdestruct` or `delegatecall` to unknown addresses.
- Constants are fine to change. New functions and changed logic are fine.

### B. Run the checks

```bash
forge fmt
forge build --sizes
forge test
npm run layout:check
```

`layout:check` compares your new code with the saved baseline and fails if an old variable moved or was removed. Do not go on if anything fails.

### C. Rehearse the upgrade locally

The goal is to see the upgrade working on a chain that already contains old loans and balances.

1. You need the OLD version running locally with some activity. If your local Anvil still has the last released version deployed, use it. If not, check out the last released commit, run the local deploy (section 1), and come back to your new code afterwards (`git stash` or switch branches). Create some state in the app: a lender supply, a loan with collateral.
2. With your changed code in the project folder, upgrade the local proxy. `TARGET` is `pool`, `collateralManager` or `oracle`:
   ```bash
   TARGET=pool forge script script/Upgrade.s.sol --rpc-url local --broadcast --unlocked --sender <Anvil Account 0 address>
   ```
3. Run `npm run start:local` and check in the app that:
   - the old supplies, loans, collateral and interest are all still there;
   - the new behaviour works;
   - a new borrow, repay and withdraw still work.

### D. Optional: rehearse on a copy of the real testnet

This is the closest test: Anvil copies the live Base Sepolia state, including the real deployed proxies, and you upgrade that copy. Nothing reaches the real network.

```bash
# Terminal 1
anvil --fork-url https://sepolia.base.org --auto-impersonate

# Terminal 2: act as the deployer account without its key (use the deployer's wallet address)
TARGET=pool forge script script/Upgrade.s.sol --rpc-url local --broadcast --unlocked --sender <deployer address>

# Check the proxy now points at the new logic
cast implementation <pool proxy address> --rpc-url local
cast call <pool proxy address> "owner()(address)" --rpc-url local
```

### E. Upgrade the real testnet contracts

Only after A to C pass:

```bash
TARGET=pool forge script script/Upgrade.s.sol --rpc-url base_sepolia --broadcast --account nexafi-deployer
```

Then:
1. Note the "New logic" address that the script prints. Verify it on Basescan (Step 2 of section 2a, with the new address in place of `$(a poolImplementation)`), and update the matching `...Implementation` entry in `public/deployments.json` (it is information only; the app does not need it).
2. Save the new baseline: `npm run layout:save`.
3. Commit and push. This also publishes any frontend changes, and Render redeploys:
   ```bash
   git add .
   git commit -m "Upgrade pool: <what changed>"
   git push
   ```
4. Test the live site with a second wallet.

### F. Changes that need new starting values

If a new variable needs a value (not just zero), add a function marked `reinitializer(2)` that sets it, and upgrade with a call to it. This needs `upgradeToAndCall(newLogic, abi.encodeCall(...))` instead of an empty call. The upgrade script sends an empty call, so ask for the script to be adapted in that case.

### G. Frontend-only changes

If only `public/` files change, no contract steps are needed: test with `npm run start:local`, then commit and push. Render redeploys.

## 4. Who can upgrade

Only the owner account can upgrade: the deployer, whose key is in your keystore. Keep it safe, and never commit keys or `.env` files. On a real network, ownership should be a multisig with a timelock so that no single key can change the contracts.

## 5. Common problems

| Message | Meaning and fix |
|---|---|
| `LOCAL_ONLY` | You ran the local script against a different network. Use `--rpc-url local` with Anvil running. |
| `BASE_SEPOLIA_ONLY` | You ran the testnet deploy without `--rpc-url base_sepolia`. |
| `BASE_SEPOLIA_OR_LOCAL_ONLY` | The upgrade script found another chain id. Check the `--rpc-url`. |
| `OwnableUnauthorizedAccount` | The key you used is not the owner. Use the deployer account. |
| `InvalidInitialization` | Someone tried to set up a contract twice. Expected on a proxy that is already live. |
| `Contracts are not deployed yet` (on localhost) | You started `npm run start:local` before running the local deploy. Deploy, then refresh. |
| `layout:check` fails | An old variable was moved or removed. Move your new variable to the end of the list. |
| MetaMask nonce errors on Local | Clear activity tab data in MetaMask Advanced settings. |
