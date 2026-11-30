// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {MockERC20} from "../src/MockERC20.sol";
import {TestnetFaucet} from "../src/TestnetFaucet.sol";

/// @title FaucetTest
/// @notice Testnet faucet: one claim per day per wallet, owner-only token list.
contract FaucetTest is Test {
    /// @notice The faucet under test.
    TestnetFaucet internal faucet;
    /// @notice First faucet token.
    MockERC20 internal firstToken;
    /// @notice Second faucet token.
    MockERC20 internal secondToken;
    /// @notice A claiming wallet.
    address internal user = makeAddr("user");

    function setUp() public {
        faucet = new TestnetFaucet(address(this));
        firstToken = new MockERC20("First", "ONE");
        secondToken = new MockERC20("Second", "TWO");
        firstToken.transferOwnership(address(faucet));
        secondToken.transferOwnership(address(faucet));
        faucet.addToken(firstToken, 100e18);
        faucet.addToken(secondToken, 5e18);
    }

    /// @notice One call mints every configured token.
    function test_ClaimAll_MintsEveryToken() public {
        vm.prank(user);
        faucet.claimAll();
        assertEq(firstToken.balanceOf(user), 100e18);
        assertEq(secondToken.balanceOf(user), 5e18);
    }

    /// @notice A second claim inside the cooldown is rejected and works again after it.
    function test_ClaimAll_CooldownApplies() public {
        vm.warp(10 days);
        vm.prank(user);
        faucet.claimAll();
        vm.warp(10 days + 1 days - 1);
        vm.expectRevert(bytes("FAUCET_COOLDOWN"));
        vm.prank(user);
        faucet.claimAll();
        vm.warp(10 days + 1 days);
        vm.prank(user);
        faucet.claimAll();
        assertEq(firstToken.balanceOf(user), 200e18);
    }

    /// @notice Only the owner can add tokens.
    function test_AddToken_OnlyTheOwner() public {
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, user));
        vm.prank(user);
        faucet.addToken(firstToken, 1e18);
    }
}
