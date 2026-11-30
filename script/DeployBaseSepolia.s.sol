// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;
import {Script} from "forge-std/Script.sol";
import {MockERC20} from "../src/MockERC20.sol";
import {CTSH} from "../src/CTSH.sol";
import {PriceOracle} from "../src/PriceOracle.sol";
import {CollateralManager} from "../src/CollateralManager.sol";
import {LendingPool} from "../src/LendingPool.sol";
import {TestnetFaucet} from "../src/TestnetFaucet.sol";

/// @title DeployBaseSepolia
/// @notice Public testnet deployment (Base Sepolia only). The deployer, whose key is passed on the command line and never stored in code, becomes the single demo admin:
/// it owns the demo price feed and seeds the pool with starting liquidity. The mock tokens are handed to a faucet so testers can claim their own tokens once a day.
/// Writes public/deployments.json and public/network.json, which makes `public/` ready to serve from any static host.
contract DeployBaseSepolia is Script {
    /// @notice Base Sepolia chain id; the script refuses to run anywhere else.
    uint256 internal constant BASE_SEPOLIA_CHAIN_ID = 84532;
    /// @notice Demo price of one mock CRDB share, in nTZS.
    uint256 internal constant CRDB_DEMO_PRICE = 2800e18;
    /// @notice Demo price of one mock NMB share, in nTZS.
    uint256 internal constant NMB_DEMO_PRICE = 1780e18;
    /// @notice nTZS the admin supplies to the pool so the first testers can borrow straight away.
    uint256 internal constant SEED_LIQUIDITY = 20_000_000e18;
    /// @notice nTZS a tester receives per daily faucet claim.
    uint256 internal constant FAUCET_NTZS = 1_000_000e18;
    /// @notice tCRDB a tester receives per daily faucet claim.
    uint256 internal constant FAUCET_CRDB = 1_000e18;
    /// @notice tNMB a tester receives per daily faucet claim.
    uint256 internal constant FAUCET_NMB = 1_000e18;

    /// @notice Runs the deployment: `forge script script/DeployBaseSepolia.s.sol --rpc-url base_sepolia --broadcast --account <keystore>`.
    function run() external {
        require(block.chainid == BASE_SEPOLIA_CHAIN_ID, "BASE_SEPOLIA_ONLY");
        vm.startBroadcast();
        (, address deployer,) = vm.readCallers();

        MockERC20 ntzs = new MockERC20("nTZS", "nTZS");
        MockERC20 crdb = new MockERC20("Mock CRDB share", "tCRDB");
        MockERC20 nmb = new MockERC20("Mock NMB share", "tNMB");

        PriceOracle oracle = new PriceOracle();
        oracle.setPrice(address(crdb), CRDB_DEMO_PRICE);
        oracle.setPrice(address(nmb), NMB_DEMO_PRICE);
        CollateralManager collateral = new CollateralManager(oracle, crdb, nmb);
        CTSH ctsh = new CTSH();
        LendingPool pool = new LendingPool(ntzs, ctsh, collateral);
        ctsh.setMinter(address(pool));
        collateral.setLendingPool(address(pool));

        // Starting liquidity from the admin, minted before the tokens move to the faucet.
        ntzs.mint(deployer, SEED_LIQUIDITY);
        ntzs.approve(address(pool), SEED_LIQUIDITY);
        pool.supply(SEED_LIQUIDITY);
        // Lock a sliver of cTSH forever so the pool never has an empty share supply (defence in depth on top of the pool's internal cash accounting).
        ctsh.transfer(address(0xdEaD), 1_000);

        // The faucet owns the mock tokens from here on.
        TestnetFaucet faucet = new TestnetFaucet(deployer);
        ntzs.transferOwnership(address(faucet));
        crdb.transferOwnership(address(faucet));
        nmb.transferOwnership(address(faucet));
        faucet.addToken(ntzs, FAUCET_NTZS);
        faucet.addToken(crdb, FAUCET_CRDB);
        faucet.addToken(nmb, FAUCET_NMB);
        vm.stopBroadcast();

        vm.writeFile(
            "public/deployments.json",
            string.concat(
                '{"ntzs":"',
                vm.toString(address(ntzs)),
                '","crdb":"',
                vm.toString(address(crdb)),
                '","nmb":"',
                vm.toString(address(nmb)),
                '","ctsh":"',
                vm.toString(address(ctsh)),
                '","oracle":"',
                vm.toString(address(oracle)),
                '","collateralManager":"',
                vm.toString(address(collateral)),
                '","pool":"',
                vm.toString(address(pool)),
                '","faucet":"',
                vm.toString(address(faucet)),
                '","deploymentBlock":"',
                vm.toString(block.number),
                '"}'
            )
        );
        vm.writeFile(
            "public/network.json",
            '{"chainName":"Base Sepolia","chainId":84532,"rpcUrl":"https://sepolia.base.org","explorer":"https://sepolia.basescan.org"}'
        );
    }
}
