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

**Terminal 2: deploy the local copy** (use the "Private Key (0)" that Anvil printed):

```bash
forge script script/DeployLocal.s.sol --rpc-url local --broadcast --private-key <Anvil Private Key 0>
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
4. Verify the three logic contracts on Basescan (same `forge verify-contract` command you used before, once per logic address from `deployments.json`). Basescan then recognises the proxies and offers "Read as Proxy" and "Write as Proxy".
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
   TARGET=pool forge script script/Upgrade.s.sol --rpc-url local --broadcast --private-key <Anvil Private Key 0>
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
1. Note the "New logic" address that the script prints. Verify it on Basescan like before, and update the matching `...Implementation` entry in `public/deployments.json` (it is information only; the app does not need it).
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
