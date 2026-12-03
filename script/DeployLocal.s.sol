// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;
import {DeployCommon} from "./DeployCommon.sol";

/// @title DeployLocal
/// @notice A private rehearsal copy of the whole app on your own computer (Anvil, chain id 31337). It runs the very same deployment steps as the testnet script,
/// but writes to public/local/ (which git ignores), so it can never touch the testnet addresses the hosted site uses.
contract DeployLocal is DeployCommon {
    /// @notice Anvil's default chain id; the script refuses to run anywhere else.
    uint256 internal constant LOCAL_CHAIN_ID = 31337;

    /// @notice Runs the deployment: `forge script script/DeployLocal.s.sol --rpc-url local --broadcast --private-key <Anvil account #0 key>`.
    function run() external {
        require(block.chainid == LOCAL_CHAIN_ID, "LOCAL_ONLY");
        vm.startBroadcast();
        (, address deployer,) = vm.readCallers();
        Deployed memory d = _deploy(deployer);
        vm.stopBroadcast();
        _write(
            d,
            "public/local",
            '{"chainName":"Local Anvil","chainId":31337,"rpcUrl":"http://127.0.0.1:8545","explorer":""}'
        );
    }
}
