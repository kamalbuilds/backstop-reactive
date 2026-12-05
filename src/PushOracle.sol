// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {IOracle} from "./IMorpho.sol";

/// @notice Morpho-compatible oracle (price scaled to 1e36) whose updates are pushed by its owner
/// and announced with an event, so a reactive contract can subscribe to every price tick.
contract PushOracle is IOracle {
    address public immutable owner;
    uint256 public price;

    event PriceSet(uint256 price);

    constructor(uint256 initialPrice) {
        owner = msg.sender;
        price = initialPrice;
        emit PriceSet(initialPrice);
    }

    function setPrice(uint256 newPrice) external {
        require(msg.sender == owner, "owner");
        price = newPrice;
        emit PriceSet(newPrice);
    }
}
