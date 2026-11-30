// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {MockERC20} from "./MockERC20.sol";

/// @title TestnetFaucet
/// @notice Testnet only: owns the mock tokens and lets anyone claim a fixed amount of each once per day.
contract TestnetFaucet is Ownable {
    /// @notice A token and the amount handed out per claim.
    struct Drip {
        MockERC20 token;
        uint256 amount;
    }
    /// @notice Time a wallet must wait between claims.
    uint256 public constant CLAIM_COOLDOWN = 1 days;
    /// @notice Tokens handed out by `claimAll`.
    Drip[] public drips;
    /// @notice Timestamp of each wallet's last claim (0 if never).
    mapping(address => uint256) public lastClaimAt;
    /// @notice Emitted when a wallet claims.
    event Claimed(address indexed account);

    /// @param initialOwner Account allowed to add tokens.
    constructor(address initialOwner) Ownable(initialOwner) {}

    /// @notice Adds a token (this faucet must own it) with its per-claim amount.
    function addToken(MockERC20 token, uint256 amount) external onlyOwner {
        drips.push(Drip(token, amount));
    }

    /// @notice Mints every configured token to the caller, once per cooldown.
    function claimAll() external {
        require(
            lastClaimAt[msg.sender] == 0 || block.timestamp >= lastClaimAt[msg.sender] + CLAIM_COOLDOWN,
            "FAUCET_COOLDOWN"
        );
        lastClaimAt[msg.sender] = block.timestamp;
        for (uint256 i; i < drips.length; i++) {
            drips[i].token.mint(msg.sender, drips[i].amount);
        }
        emit Claimed(msg.sender);
    }

    /// @notice Number of configured tokens.
    function dripCount() external view returns (uint256) {
        return drips.length;
    }
}
