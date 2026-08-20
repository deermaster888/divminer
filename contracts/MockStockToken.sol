// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import "@openzeppelin/contracts/access/Ownable.sol";

/// @title MockStockToken
/// @notice A valueless mock ERC-20 representing a "Stock Token" for simulation only.
///         Deployed on Robinhood testnet (chain 46630). Not a real security.
contract MockStockToken is ERC20, Ownable {
    constructor(
        string memory name_,
        string memory symbol_,
        uint256 initialSupply
    ) ERC20(name_, symbol_) Ownable(msg.sender) {
        _mint(msg.sender, initialSupply);
    }

    /// @notice Anyone can mint on testnet for simulation convenience
    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }
}