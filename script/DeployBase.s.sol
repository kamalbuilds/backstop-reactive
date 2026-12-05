// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Script, console2} from "forge-std/Script.sol";
import {IMorpho, MarketParams} from "../src/IMorpho.sol";
import {PushOracle} from "../src/PushOracle.sol";
import {TestToken} from "../src/TestToken.sol";
import {BackstopVault} from "../src/BackstopVault.sol";

/// Base Sepolia side: tokens, oracle, a real Morpho Blue market, the BackstopVault, and seed liquidity.
/// RX_ADDR is the BackstopReactive address the deployer will get on Lasna (precomputed from its nonce).
contract DeployBase is Script {
    IMorpho constant MORPHO = IMorpho(0xBBBBBbbBBb9cC5e90e3b3Af64bdAF62C37EEFFCb);
    address constant IRM = 0x46415998764C29aB2a25CbeA6254146D50D22687;
    address constant CALLBACK_PROXY = 0x476F44b11F5C942c58f4c8E3d0300E5710743585;
    uint256 constant LLTV = 0.86e18;

    function run() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        address rx = vm.envAddress("RX_ADDR");
        address deployer = vm.addr(pk);

        vm.startBroadcast(pk);
        TestToken usd = new TestToken("Backstop Test USD", "tUSD");
        TestToken weth = new TestToken("Backstop Test WETH", "tWETH");
        PushOracle oracle = new PushOracle(3000e36);
        MarketParams memory params = MarketParams(address(usd), address(weth), address(oracle), IRM, LLTV);
        MORPHO.createMarket(params);
        BackstopVault vault = new BackstopVault{value: 0.003 ether}(MORPHO, params, CALLBACK_PROXY, rx);

        usd.mint(deployer, 400_000e18);
        usd.approve(address(MORPHO), type(uint256).max);
        MORPHO.supply(params, 200_000e18, 0, deployer, "");
        usd.approve(address(vault), type(uint256).max);
        vault.deposit(100_000e18);
        vm.stopBroadcast();

        bytes32 id = keccak256(abi.encode(params));
        string memory o = "base";
        vm.serializeAddress(o, "tUSD", address(usd));
        vm.serializeAddress(o, "tWETH", address(weth));
        vm.serializeAddress(o, "oracle", address(oracle));
        vm.serializeAddress(o, "vault", address(vault));
        vm.serializeAddress(o, "reactive", rx);
        vm.serializeAddress(o, "morpho", address(MORPHO));
        vm.serializeUint(o, "lltv", LLTV);
        string memory json = vm.serializeBytes32(o, "marketId", id);
        vm.writeJson(json, "./deployments/base-sepolia.json");
        console2.log("vault", address(vault));
    }
}
