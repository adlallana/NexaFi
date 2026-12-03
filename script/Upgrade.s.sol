// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;
import {Script, console} from "forge-std/Script.sol";
import {UUPSUpgradeable} from "@openzeppelin/contracts/proxy/utils/UUPSUpgradeable.sol";
import {PriceOracle} from "../src/PriceOracle.sol";
import {CollateralManager} from "../src/CollateralManager.sol";
import {LendingPool} from "../src/LendingPool.sol";

/// @title Upgrade
/// @notice Points one of the deployed proxies at freshly deployed logic. Balances, loans and settings stay in the proxy, so nothing is lost.
/// Works on both networks: on Anvil (chain 31337) it reads public/local/deployments.json, on Base Sepolia (84532) it reads public/deployments.json.
/// Run with the owner's key (the deployer):
///   local:   `TARGET=pool forge script script/Upgrade.s.sol --rpc-url local --broadcast --private-key <Anvil account #0 key>`
///   testnet: `TARGET=pool forge script script/Upgrade.s.sol --rpc-url base_sepolia --broadcast --account <keystore>`
/// TARGET is `pool`, `collateralManager` or `oracle`.
/// Compile the NEW version of the contract first. Only ever add new state variables at the END of the existing list.
contract Upgrade is Script {
    /// @notice Base Sepolia chain id.
    uint256 internal constant BASE_SEPOLIA_CHAIN_ID = 84532;
    /// @notice Anvil's default chain id.
    uint256 internal constant LOCAL_CHAIN_ID = 31337;

    /// @notice Deploys the new logic for `TARGET` and switches the proxy to it.
    function run() external {
        require(block.chainid == BASE_SEPOLIA_CHAIN_ID || block.chainid == LOCAL_CHAIN_ID, "BASE_SEPOLIA_OR_LOCAL_ONLY");
        bytes32 target = keccak256(bytes(vm.envString("TARGET")));
        string memory json =
            vm.readFile(block.chainid == LOCAL_CHAIN_ID ? "public/local/deployments.json" : "public/deployments.json");
        vm.startBroadcast();
        address newLogic;
        address proxy;
        if (target == keccak256("pool")) {
            proxy = vm.parseJsonAddress(json, ".pool");
            newLogic = address(new LendingPool());
        } else if (target == keccak256("collateralManager")) {
            proxy = vm.parseJsonAddress(json, ".collateralManager");
            newLogic = address(new CollateralManager());
        } else if (target == keccak256("oracle")) {
            proxy = vm.parseJsonAddress(json, ".oracle");
            newLogic = address(new PriceOracle());
        } else {
            revert("TARGET_MUST_BE_pool_collateralManager_or_oracle");
        }
        UUPSUpgradeable(proxy).upgradeToAndCall(newLogic, "");
        vm.stopBroadcast();
        console.log("Proxy:", proxy);
        console.log("New logic:", newLogic);
    }
}
