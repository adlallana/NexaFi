// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {BaseTest} from "./BaseTest.sol";
import {MockERC20} from "../src/MockERC20.sol";

/// @title SafetyTest
/// @notice Donation (share-inflation) attack, emergency pause and oracle price-change limit.
contract SafetyTest is BaseTest {
    // ───────────── Donation / share-inflation attack ─────────────

    /// @notice nTZS sent straight to the pool does not change pool assets, the cTSH price or lendable cash.
    function test_Donation_DoesNotMoveThePrice() public {
        _supply(lender, LIQUIDITY);
        vm.prank(stranger);
        ntzs.transfer(address(pool), 50_000_000e18);
        assertEq(pool.totalPoolAssets(), LIQUIDITY);
        assertEq(pool.exchangeRate(), 1e18);
        assertEq(pool.availableCash(), LIQUIDITY);
    }

    /// @notice The classic attack: first depositor puts in 1 wei, donates a large amount, then a victim deposits. The victim still receives a fair number of shares.
    function test_Donation_ClassicFirstDepositorAttackFails() public {
        _supply(stranger, 1);
        vm.prank(stranger);
        ntzs.transfer(address(pool), 10_000_000e18);
        _supply(secondLender, 10_000_000e18);
        assertEq(ctsh.balanceOf(secondLender), 10_000_000e18);
        assertEq(pool.suppliedBalanceOf(secondLender), 10_000_000e18);
        assertEq(pool.suppliedBalanceOf(stranger), 1);
    }

    /// @notice A tiny deposit after a donation still mints shares one-for-one.
    function test_Donation_TinyDepositAfterDonationStillMints() public {
        _supply(lender, LIQUIDITY);
        vm.prank(stranger);
        ntzs.transfer(address(pool), 1_000_000e18);
        _supply(secondLender, 1);
        assertEq(ctsh.balanceOf(secondLender), 1);
    }

    // ───────────── Emergency pause ─────────────

    /// @notice Only the owner can pause.
    function test_Pause_OnlyOwner() public {
        _expectNotOwner(stranger);
        vm.prank(stranger);
        pool.setEmergencyPause(true);
        vm.prank(admin);
        pool.setEmergencyPause(true);
        assertTrue(pool.emergencyPaused());
    }

    /// @notice While paused, new supply, new collateral and new borrows are refused.
    function test_Pause_BlocksSupplyDepositAndBorrow() public {
        _supply(lender, LIQUIDITY);
        _deposit(borrower, nmb, 10_000e18);
        vm.prank(admin);
        pool.setEmergencyPause(true);

        vm.startPrank(secondLender);
        ntzs.approve(address(pool), 1e18);
        vm.expectRevert(bytes("PAUSED"));
        pool.supply(1e18);
        vm.stopPrank();

        vm.startPrank(borrower);
        nmb.approve(address(collateralManager), 1e18);
        vm.expectRevert(bytes("PAUSED"));
        pool.depositCollateral(address(nmb), 1e18);
        vm.expectRevert(bytes("PAUSED"));
        pool.borrow(1_000_000e18);
        vm.stopPrank();
    }

    /// @notice While paused, users can still repay, withdraw, take their collateral back and be liquidated.
    function test_Pause_KeepsExitsAndLiquidationsOpen() public {
        _openShareLoan();
        vm.prank(admin);
        pool.setEmergencyPause(true);

        _withdraw(lender, 1_000e18);
        _repay(borrower, 1_000_000e18);

        _setPrice(nmb, 1_000e18);
        _liquidate(liquidator, borrower, nmb, 5_000_000e18);
        assertGt(nmb.balanceOf(liquidator), 0);

        _setPrice(nmb, 1_500e18);
        _repayAll(borrower);
        uint256 left = collateralManager.collateralBalances(borrower, address(nmb));
        vm.prank(borrower);
        pool.withdrawCollateral(address(nmb), left);
        assertEq(nmb.balanceOf(borrower), STARTING_COLLATERAL - 10_000e18 + left);
    }

    /// @notice Unpausing restores normal operation.
    function test_Pause_CanBeLifted() public {
        vm.startPrank(admin);
        pool.setEmergencyPause(true);
        pool.setEmergencyPause(false);
        vm.stopPrank();
        _supply(lender, 1e18);
        assertEq(ctsh.balanceOf(lender), 1e18);
    }

    // ───────────── Oracle price-change limit ─────────────

    /// @notice A move of exactly 50% is allowed, in both directions.
    function test_Oracle_HalfMoveAllowed() public {
        vm.startPrank(admin);
        oracle.setPrice(address(nmb), 890e18);
        oracle.setPrice(address(nmb), 1_335e18);
        vm.stopPrank();
        assertEq(oracle.getPrice(address(nmb)), 1_335e18);
    }

    /// @notice A move beyond 50% reverts, up or down.
    function test_Oracle_LargeMoveReverts() public {
        vm.startPrank(admin);
        vm.expectRevert(bytes("PRICE_CHANGE_TOO_LARGE"));
        oracle.setPrice(address(nmb), 889e18);
        vm.expectRevert(bytes("PRICE_CHANGE_TOO_LARGE"));
        oracle.setPrice(address(nmb), 2_671e18);
        vm.stopPrank();
        assertEq(oracle.getPrice(address(nmb)), NMB_PRICE);
    }

    /// @notice Zero is never a valid price, and an asset's first price is not limited.
    function test_Oracle_ZeroRevertsAndFirstPriceIsFree() public {
        vm.startPrank(admin);
        vm.expectRevert(bytes("ZERO_PRICE"));
        oracle.setPrice(address(nmb), 0);
        oracle.setPrice(address(0xBEEF), 123e18);
        vm.stopPrank();
        assertEq(oracle.getPrice(address(0xBEEF)), 123e18);
    }

    // ───────────── Price freeze (25% move) ─────────────

    /// @notice A move under 25% does not freeze; 25% or more does, up or down.
    function test_Freeze_TriggersAtTwentyFivePercent() public {
        _setPriceKeepFreeze(nmb, 1_400e18); // -21.3%
        assertFalse(oracle.frozen(address(nmb)));
        _setPriceKeepFreeze(nmb, 1_050e18); // -25.0% exactly
        assertTrue(oracle.frozen(address(nmb)));
        assertFalse(oracle.frozen(address(crdb)));
        vm.prank(admin);
        oracle.resume(address(nmb));
        _setPriceKeepFreeze(nmb, 1_400e18); // +33%
        assertTrue(oracle.frozen(address(nmb)));
    }

    /// @notice Only the owner can resume, and only a frozen asset.
    function test_Freeze_ResumeRules() public {
        _setPriceKeepFreeze(nmb, 1_000e18);
        _expectNotOwner(stranger);
        vm.prank(stranger);
        oracle.resume(address(nmb));
        vm.startPrank(admin);
        oracle.resume(address(nmb));
        assertFalse(oracle.frozen(address(nmb)));
        vm.expectRevert(bytes("NOT_FROZEN"));
        oracle.resume(address(nmb));
        vm.stopPrank();
    }

    /// @notice While frozen: borrow, collateral withdrawal and liquidation are blocked for borrowers holding the asset. Repay, supply, withdraw and deposit stay open.
    function test_Freeze_BlocksPriceDependentActions() public {
        _openShareLoan();
        _setPriceKeepFreeze(nmb, 1_000e18); // makes the loan unhealthy, but the freeze blocks liquidation

        vm.startPrank(liquidator);
        ntzs.approve(address(pool), 1_000_000e18);
        vm.expectRevert(bytes("PRICE_FROZEN"));
        pool.liquidate(borrower, address(nmb), 1_000_000e18);
        vm.stopPrank();
        vm.prank(borrower);
        vm.expectRevert(bytes("PRICE_FROZEN"));
        pool.borrow(1e18);
        vm.prank(borrower);
        vm.expectRevert(bytes("PRICE_FROZEN"));
        pool.withdrawCollateral(address(nmb), 1e18);

        _repay(borrower, 1_000_000e18);
        _supply(secondLender, 1_000e18);
        _withdraw(lender, 1_000e18);
        _deposit(borrower, nmb, 1e18);
    }

    /// @notice A borrower with only the other asset is unaffected by a frozen asset.
    function test_Freeze_OnlyAffectsBorrowersHoldingThatAsset() public {
        _supply(lender, LIQUIDITY);
        _deposit(borrower, crdb, 1_000e18);
        _setPriceKeepFreeze(nmb, 1_000e18);
        _borrow(borrower, 1_000_000e18);
        assertEq(pool.totalDebtOf(borrower), 1_000_000e18);
    }

    /// @notice After the admin resumes, liquidation works at the new price.
    function test_Freeze_ResumeReopensLiquidation() public {
        _openShareLoan();
        _setPriceKeepFreeze(nmb, 1_000e18);
        vm.prank(admin);
        oracle.resume(address(nmb));
        _liquidate(liquidator, borrower, nmb, 5_000_000e18);
        assertGt(nmb.balanceOf(liquidator), 0);
    }
}
