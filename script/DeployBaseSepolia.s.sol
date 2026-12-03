// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;
import {DeployCommon} from "./DeployCommon.sol";

/// @title DeployBaseSepolia
/// @notice Public testnet deployment (Base Sepolia only). The deployer, whose key is passed on the command line and never stored in code, becomes the single demo admin:
/// it owns the demo price feed, can upgrade the contracts, and seeds the pool with starting liquidity. The mock tokens are handed to a faucet so testers can claim their own tokens once a day.
/// Writes public/deployments.json (always) and public/network.json (only if it does not exist yet, so a custom RPC URL you set there is never overwritten).
contract DeployBaseSepolia is DeployCommon {
    /// @notice Base Sepolia chain id; the script refuses to run anywhere else.
    uint256 internal constant BASE_SEPOLIA_CHAIN_ID = 84532;

    /// @notice Runs the deployment: `forge script script/DeployBaseSepolia.s.sol --rpc-url base_sepolia --broadcast --account <keystore>`.
    function run() external {
        require(block.chainid == BASE_SEPOLIA_CHAIN_ID, "BASE_SEPOLIA_ONLY");
        vm.startBroadcast();
        (, address deployer,) = vm.readCallers();
        Deployed memory d = _deploy(deployer);
        vm.stopBroadcast();
        string memory networkJson = vm.exists("public/network.json")
            ? ""
            : '{"chainName":"Base Sepolia","chainId":84532,"rpcUrl":"https://sepolia.base.org","explorer":"https://sepolia.basescan.org"}';
        _write(d, "public", networkJson);
    }
}
