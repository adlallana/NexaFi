// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {ERC1967Proxy} from "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import {MockERC20} from "../src/MockERC20.sol";
import {CTSH} from "../src/CTSH.sol";
import {PriceOracle} from "../src/PriceOracle.sol";
import {CollateralManager} from "../src/CollateralManager.sol";
import {LendingPool} from "../src/LendingPool.sol";

/// @title BaseTest
/// @notice Shared deployment, actors, constants and helper actions for the demo test suites.
abstract contract BaseTest is Test {
    /// @notice Basis-point denominator.
    uint256 internal constant BPS = 10_000;
    /// @notice Default lender liquidity (100 million nTZS).
    uint256 internal constant LIQUIDITY = 100_000_000e18;
    /// @notice Demo price of one tCRDB share.
    uint256 internal constant CRDB_PRICE = 2800e18;
    /// @notice Demo price of one tNMB share.
    uint256 internal constant NMB_PRICE = 1780e18;
    /// @notice nTZS balance minted to every actor.
    uint256 internal constant STARTING_NTZS = 10_000_000_000e18;
    /// @notice Collateral balance of each share token minted to the borrower.
    uint256 internal constant STARTING_COLLATERAL = 1_000_000e18;

    /// @notice The nTZS token.
    MockERC20 internal ntzs;
    /// @notice Mock CRDB share.
    MockERC20 internal crdb;
    /// @notice Mock NMB share.
    MockERC20 internal nmb;
    /// @notice Demo price feed.
    PriceOracle internal oracle;
    /// @notice Collateral custody and valuation.
    CollateralManager internal collateralManager;
    /// @notice Lender receipt token.
    CTSH internal ctsh;
    /// @notice The lending pool.
    LendingPool internal pool;

    /// @notice The single demo admin.
    address internal admin = makeAddr("admin");
    /// @notice First lender.
    address internal lender = makeAddr("lender");
    /// @notice Second lender.
    address internal secondLender = makeAddr("secondLender");
    /// @notice The borrower.
    address internal borrower = makeAddr("borrower");
    /// @notice Account with no special rights.
    address internal stranger = makeAddr("stranger");
    /// @notice Account that liquidates unhealthy loans.
    address internal liquidator = makeAddr("liquidator");

    /// @notice The test clock. Tests must advance time through the helpers below, never with `vm.warp(block.timestamp + x)`:
    /// with the via-IR compiler the optimizer reuses repeated `block.timestamp` reads, so a second relative warp silently does nothing.
    uint256 internal currentTimestamp;

    /// @notice Deploys the demo exactly like the deploy script (pool, collateral manager and oracle behind UUPS proxies) and funds all actors.
    function setUp() public virtual {
        currentTimestamp = block.timestamp;
        vm.startPrank(admin);
        ntzs = new MockERC20("nTZS", "nTZS");
        crdb = new MockERC20("Mock CRDB share", "tCRDB");
        nmb = new MockERC20("Mock NMB share", "tNMB");
        oracle = PriceOracle(_proxy(address(new PriceOracle()), abi.encodeCall(PriceOracle.initialize, (admin))));
        oracle.setPrice(address(crdb), CRDB_PRICE);
        oracle.setPrice(address(nmb), NMB_PRICE);
        collateralManager = CollateralManager(
            _proxy(
                address(new CollateralManager()),
                abi.encodeCall(CollateralManager.initialize, (admin, oracle, crdb, nmb))
            )
        );
        ctsh = new CTSH();
        pool = LendingPool(
            _proxy(
                address(new LendingPool()),
                abi.encodeCall(LendingPool.initialize, (admin, ntzs, ctsh, collateralManager))
            )
        );
        ctsh.setMinter(address(pool));
        collateralManager.setLendingPool(address(pool));
        address[5] memory actors = [lender, secondLender, borrower, stranger, liquidator];
        for (uint256 i; i < actors.length; i++) {
            ntzs.mint(actors[i], STARTING_NTZS);
        }
        crdb.mint(borrower, STARTING_COLLATERAL);
        nmb.mint(borrower, STARTING_COLLATERAL);
        vm.stopPrank();
    }

    /// @notice Puts `implementation` behind an ERC1967 proxy and runs `initData` on it, exactly like the deploy script.
    function _proxy(address implementation, bytes memory initData) internal returns (address) {
        return address(new ERC1967Proxy(implementation, initData));
    }

    /// @notice Moves the chain to an absolute timestamp and keeps the test clock in sync.
    function _warpTo(uint256 timestamp) internal {
        currentTimestamp = timestamp;
        vm.warp(timestamp);
    }

    /// @notice Advances the chain by `secondsToAdvance` seconds from the test clock.
    function _advanceTime(uint256 secondsToAdvance) internal {
        _warpTo(currentTimestamp + secondsToAdvance);
    }

    /// @notice Lender supplies `amount` nTZS.
    function _supply(address who, uint256 amount) internal {
        vm.startPrank(who);
        ntzs.approve(address(pool), amount);
        pool.supply(amount);
        vm.stopPrank();
    }

    /// @notice Lender withdraws by burning `ctshAmount` cTSH.
    function _withdraw(address who, uint256 ctshAmount) internal {
        vm.startPrank(who);
        ctsh.approve(address(pool), ctshAmount);
        pool.withdraw(ctshAmount);
        vm.stopPrank();
    }

    /// @notice Borrower locks `amount` of `token` as collateral.
    function _deposit(address who, MockERC20 token, uint256 amount) internal {
        vm.startPrank(who);
        token.approve(address(collateralManager), amount);
        pool.depositCollateral(address(token), amount);
        vm.stopPrank();
    }

    /// @notice Borrower borrows `amount` nTZS.
    function _borrow(address who, uint256 amount) internal {
        vm.prank(who);
        pool.borrow(amount);
    }

    /// @notice Borrower repays up to `amount` nTZS.
    function _repay(address who, uint256 amount) internal {
        vm.startPrank(who);
        ntzs.approve(address(pool), amount);
        pool.repay(amount);
        vm.stopPrank();
    }

    /// @notice Borrower repays the exact debt.
    function _repayAll(address who) internal {
        vm.startPrank(who);
        ntzs.approve(address(pool), type(uint256).max);
        pool.repayAll();
        vm.stopPrank();
    }

    /// @notice Standard scenario: 100M liquidity, borrower locks 10,000 NMB (17.8M nTZS) and borrows 10M nTZS.
    function _openShareLoan() internal {
        _supply(lender, LIQUIDITY);
        _deposit(borrower, nmb, 10_000e18);
        _borrow(borrower, 10_000_000e18);
    }

    /// @notice Liquidator repays up to `amount` of the borrower's debt in exchange for `token` collateral.
    function _liquidate(address who, address debtor, MockERC20 token, uint256 amount) internal {
        vm.startPrank(who);
        ntzs.approve(address(pool), amount);
        pool.liquidate(debtor, address(token), amount);
        vm.stopPrank();
    }

    /// @notice Admin sets the demo price of `token` and, if the move froze the asset, resumes it right away.
    function _setPrice(MockERC20 token, uint256 price) internal {
        vm.startPrank(admin);
        oracle.setPrice(address(token), price);
        if (oracle.frozen(address(token))) oracle.resume(address(token));
        vm.stopPrank();
    }

    /// @notice Admin sets the demo price and leaves any freeze in place.
    function _setPriceKeepFreeze(MockERC20 token, uint256 price) internal {
        vm.prank(admin);
        oracle.setPrice(address(token), price);
    }

    /// @notice Expects the next call to revert because `account` is not the Ownable owner.
    function _expectNotOwner(address account) internal {
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, account));
    }
}
