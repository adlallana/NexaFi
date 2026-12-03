// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;
import {Script} from "forge-std/Script.sol";
import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {MockERC20} from "../src/MockERC20.sol";
import {CTSH} from "../src/CTSH.sol";
import {PriceOracle} from "../src/PriceOracle.sol";
import {CollateralManager} from "../src/CollateralManager.sol";
import {LendingPool} from "../src/LendingPool.sol";
import {TestnetFaucet} from "../src/TestnetFaucet.sol";

/// @title DeployCommon
/// @notice The deployment steps shared by the local (Anvil) and Base Sepolia scripts, so what you rehearse locally is exactly what goes to the testnet.
/// The oracle, collateral manager and pool are UPGRADEABLE: each is an ERC1967 (UUPS) proxy that the admin can point at new logic later (see script/Upgrade.s.sol). The proxy addresses are the ones the app uses.
abstract contract DeployCommon is Script {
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

    /// @notice Every address the deployment creates. Kept in one struct so the script stays simple for the compiler.
    struct Deployed {
        MockERC20 ntzs;
        MockERC20 crdb;
        MockERC20 nmb;
        PriceOracle oracle;
        CollateralManager collateral;
        CTSH ctsh;
        LendingPool pool;
        TestnetFaucet faucet;
        address oracleLogic;
        address collateralLogic;
        address poolLogic;
    }

    /// @notice Deploys tokens, the three upgradeable contracts (logic + proxy each), the faucet and the starting liquidity.
    function _deploy(address deployer) internal returns (Deployed memory d) {
        d.ntzs = new MockERC20("nTZS", "nTZS");
        d.crdb = new MockERC20("Mock CRDB share", "tCRDB");
        d.nmb = new MockERC20("Mock NMB share", "tNMB");

        // Price feed: logic contract, then the proxy the app talks to (the deployer becomes its owner).
        d.oracleLogic = address(new PriceOracle());
        d.oracle =
            PriceOracle(address(new ERC1967Proxy(d.oracleLogic, abi.encodeCall(PriceOracle.initialize, (deployer)))));
        d.oracle.setPrice(address(d.crdb), CRDB_DEMO_PRICE);
        d.oracle.setPrice(address(d.nmb), NMB_DEMO_PRICE);

        d.collateralLogic = address(new CollateralManager());
        d.collateral = CollateralManager(
            address(
                new ERC1967Proxy(
                    d.collateralLogic, abi.encodeCall(CollateralManager.initialize, (deployer, d.oracle, d.crdb, d.nmb))
                )
            )
        );

        d.ctsh = new CTSH();
        d.poolLogic = address(new LendingPool());
        d.pool = LendingPool(
            address(
                new ERC1967Proxy(
                    d.poolLogic, abi.encodeCall(LendingPool.initialize, (deployer, d.ntzs, d.ctsh, d.collateral))
                )
            )
        );
        d.ctsh.setMinter(address(d.pool));
        d.collateral.setLendingPool(address(d.pool));

        // Starting liquidity from the admin, minted before the tokens move to the faucet.
        d.ntzs.mint(deployer, SEED_LIQUIDITY);
        d.ntzs.approve(address(d.pool), SEED_LIQUIDITY);
        d.pool.supply(SEED_LIQUIDITY);
        // Lock a sliver of cTSH forever so the pool never has an empty share supply (defence in depth on top of the pool's internal cash accounting).
        d.ctsh.transfer(address(0xdEaD), 1_000);

        // The faucet owns the mock tokens from here on.
        d.faucet = new TestnetFaucet(deployer);
        d.ntzs.transferOwnership(address(d.faucet));
        d.crdb.transferOwnership(address(d.faucet));
        d.nmb.transferOwnership(address(d.faucet));
        d.faucet.addToken(d.ntzs, FAUCET_NTZS);
        d.faucet.addToken(d.crdb, FAUCET_CRDB);
        d.faucet.addToken(d.nmb, FAUCET_NMB);
    }

    /// @notice Writes `deployments.json` (and `network.json` when `networkJson` is not empty) into `dir`. `oracle`, `collateralManager` and `pool` are the proxy addresses; the `...Implementation` entries are only for information.
    function _write(Deployed memory d, string memory dir, string memory networkJson) internal {
        vm.createDir(dir, true);
        string memory tokens = string.concat(
            '{"ntzs":"',
            vm.toString(address(d.ntzs)),
            '","crdb":"',
            vm.toString(address(d.crdb)),
            '","nmb":"',
            vm.toString(address(d.nmb)),
            '","ctsh":"',
            vm.toString(address(d.ctsh)),
            '","faucet":"',
            vm.toString(address(d.faucet))
        );
        string memory core = string.concat(
            '","oracle":"',
            vm.toString(address(d.oracle)),
            '","collateralManager":"',
            vm.toString(address(d.collateral)),
            '","pool":"',
            vm.toString(address(d.pool))
        );
        string memory logic = string.concat(
            '","oracleImplementation":"',
            vm.toString(d.oracleLogic),
            '","collateralManagerImplementation":"',
            vm.toString(d.collateralLogic),
            '","poolImplementation":"',
            vm.toString(d.poolLogic),
            '","deploymentBlock":"',
            vm.toString(block.number),
            '"}'
        );
        vm.writeFile(string.concat(dir, "/deployments.json"), string.concat(tokens, core, logic));
        if (bytes(networkJson).length > 0) vm.writeFile(string.concat(dir, "/network.json"), networkJson);
    }
}
