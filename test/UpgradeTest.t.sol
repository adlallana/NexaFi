// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {Initializable} from "@openzeppelin/contracts/proxy/utils/Initializable.sol";
import {BaseTest} from "./BaseTest.sol";
import {LendingPool} from "../src/LendingPool.sol";
import {CollateralManager} from "../src/CollateralManager.sol";
import {PriceOracle} from "../src/PriceOracle.sol";

/// @notice A pretend next version of the pool, with one new function, used to prove an upgrade keeps all state.
contract LendingPoolV2 is LendingPool {
    /// @notice New code that only exists after the upgrade.
    function version() external pure returns (uint256) {
        return 2;
    }
}

/// @notice A pretend next version of the collateral manager.
contract CollateralManagerV2 is CollateralManager {
    /// @notice New code that only exists after the upgrade.
    function version() external pure returns (uint256) {
        return 2;
    }
}

/// @notice A pretend next version of the oracle.
contract PriceOracleV2 is PriceOracle {
    /// @notice New code that only exists after the upgrade.
    function version() external pure returns (uint256) {
        return 2;
    }
}

/// @title UpgradeTest
/// @notice The pool, collateral manager and oracle are UUPS proxies: they cannot be set up twice, only the owner can upgrade them, and an upgrade keeps every balance.
contract UpgradeTest is BaseTest {
    /// @notice The standard ERC1967 slot that holds a proxy's current logic address.
    bytes32 internal constant IMPLEMENTATION_SLOT = 0x360894a13ba1a3210667c828492db98dca3e2076cc3735a920a3ca505d382bbc;

    function _logicOf(address proxy) internal view returns (address) {
        return address(uint160(uint256(vm.load(proxy, IMPLEMENTATION_SLOT))));
    }

    /// @notice The bare logic contracts can never be set up or used directly.
    function test_LogicContracts_CannotBeInitialised() public {
        LendingPool logic = new LendingPool();
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        logic.initialize(admin, ntzs, ctsh, collateralManager);
    }

    /// @notice A live proxy cannot be initialised a second time (nobody can take over ownership).
    function test_Proxies_CannotBeInitialisedTwice() public {
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        pool.initialize(stranger, ntzs, ctsh, collateralManager);
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        collateralManager.initialize(stranger, oracle, crdb, nmb);
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        oracle.initialize(stranger);
    }

    /// @notice The admin is the owner of all three proxies.
    function test_Admin_OwnsTheProxies() public view {
        assertEq(pool.owner(), admin);
        assertEq(collateralManager.owner(), admin);
        assertEq(oracle.owner(), admin);
    }

    /// @notice Only the owner can switch any proxy to new logic.
    function test_OnlyOwner_CanUpgrade() public {
        address poolV2 = address(new LendingPoolV2());
        address collateralV2 = address(new CollateralManagerV2());
        address oracleV2 = address(new PriceOracleV2());
        bytes memory notOwner = abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, stranger);
        vm.startPrank(stranger);
        vm.expectRevert(notOwner);
        pool.upgradeToAndCall(poolV2, "");
        vm.expectRevert(notOwner);
        collateralManager.upgradeToAndCall(collateralV2, "");
        vm.expectRevert(notOwner);
        oracle.upgradeToAndCall(oracleV2, "");
        vm.stopPrank();
    }

    /// @notice Upgrading the pool keeps the lender's balance, the open loan and its interest, and the new code works.
    function test_UpgradePool_KeepsStateAndAddsNewCode() public {
        _supply(lender, LIQUIDITY);
        _deposit(borrower, nmb, 100_000e18);
        _borrow(borrower, 10_000_000e18);
        _advanceTime(73 days);
        uint256 debtBefore = pool.totalDebtOf(borrower);
        uint256 assetsBefore = pool.totalPoolAssets();
        uint256 cashBefore = pool.trackedCash();
        assertEq(debtBefore, 10_120_000e18);

        address logic = address(new LendingPoolV2());
        vm.prank(admin);
        pool.upgradeToAndCall(logic, "");

        assertEq(_logicOf(address(pool)), logic);
        assertEq(LendingPoolV2(address(pool)).version(), 2);
        assertEq(pool.owner(), admin);
        assertEq(pool.totalDebtOf(borrower), debtBefore);
        assertEq(pool.totalPoolAssets(), assetsBefore);
        assertEq(pool.trackedCash(), cashBefore);
        assertEq(address(pool.collateralManager()), address(collateralManager));

        // The pool still works after the upgrade: the loan is repaid and the collateral comes back.
        _repayAll(borrower);
        assertEq(pool.totalDebtOf(borrower), 0);
        vm.prank(borrower);
        pool.withdrawCollateral(address(nmb), 100_000e18);
        assertEq(nmb.balanceOf(borrower), STARTING_COLLATERAL);
    }

    /// @notice Upgrading the collateral manager keeps every borrower's locked collateral.
    function test_UpgradeCollateralManager_KeepsBalances() public {
        _deposit(borrower, nmb, 100_000e18);
        address logic = address(new CollateralManagerV2());
        vm.prank(admin);
        collateralManager.upgradeToAndCall(logic, "");
        assertEq(CollateralManagerV2(address(collateralManager)).version(), 2);
        assertEq(collateralManager.collateralBalances(borrower, address(nmb)), 100_000e18);
        assertEq(collateralManager.lendingPool(), address(pool));
        assertEq(address(collateralManager.priceOracle()), address(oracle));
    }

    /// @notice Upgrading the oracle keeps the prices.
    function test_UpgradeOracle_KeepsPrices() public {
        address logic = address(new PriceOracleV2());
        vm.prank(admin);
        oracle.upgradeToAndCall(logic, "");
        assertEq(PriceOracleV2(address(oracle)).version(), 2);
        assertEq(oracle.getPrice(address(nmb)), NMB_PRICE);
        assertEq(oracle.getPrice(address(crdb)), CRDB_PRICE);
    }

    /// @notice A proxy cannot be pointed at something that is not an upgradeable contract (that would lock the pool forever).
    function test_Upgrade_RejectsNonUpgradeableTarget() public {
        vm.prank(admin);
        vm.expectRevert();
        pool.upgradeToAndCall(address(ntzs), "");
    }
}
