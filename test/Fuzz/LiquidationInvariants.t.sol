// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";
import {StdInvariant} from "forge-std/StdInvariant.sol";
import {DSCEngine} from "src/DSCEngine.sol";
import {DecentralizedStableCoin} from "src/DecentralizedStableCoin.sol";
import {HelperConfig} from "script/HelperConfig.sol";
import {DeployDSC} from "script/DeployDSC.sol";
import {ERC20Mock} from "test/Mock/ERC20Mock.sol";
import {ContinueOnRevertHandler} from "test/Fuzz/ContinueOnRevertHandler.sol";
import {console} from "forge-std/console.sol";

contract LiquidationInvariants is StdInvariant, Test {
    DSCEngine public dscEngine;
    DecentralizedStableCoin public dsc;
    HelperConfig public helperConfig;
    ContinueOnRevertHandler public handler;

    address public ethUsdPriceFeed;
    address public btcUsdPriceFeed;
    address public weth;
    address public wbtc;

    function setUp() external {
        DeployDSC deployer = new DeployDSC();
        (dsc, dscEngine, helperConfig) = deployer.run();
        (ethUsdPriceFeed, btcUsdPriceFeed, weth, wbtc,) = helperConfig.activeNetworkConfig();

        handler = new ContinueOnRevertHandler(dscEngine, dsc);
        targetContract(address(handler));

        // 不在setup中创建清算位置，让模糊测试自然地创建
    }

    function invariant_protocolMustHaveMoreValueThanTotalSupplyAfterLiquidation() public view {
        uint256 totalSupply = dsc.totalSupply();

        // 如果没有铸造任何DSC，不需要检查
        if (totalSupply == 0) {
            return;
        }

        uint256 wethDeposited = ERC20Mock(weth).balanceOf(address(dscEngine));
        uint256 wbtcDeposited = ERC20Mock(wbtc).balanceOf(address(dscEngine));

        uint256 wethValue = dscEngine.getUsdValue(weth, wethDeposited);
        uint256 wbtcValue = dscEngine.getUsdValue(wbtc, wbtcDeposited);

        console.log("Total DSC supply:", totalSupply);
        console.log("Total collateral value (USD):", wethValue + wbtcValue);

        assert(wethValue + wbtcValue >= totalSupply);
    }

    function invariant_liquidatedUserHealthFactorShouldNotDecrease() public view {
        // 在清算后，用户的健康因子应该得到改善
        // 这个测试简化为检查没有用户的健康因子过低
        address liquidatedUser = handler.userToBeLiquidated();

        (uint256 userDscMinted,) = dscEngine.getAccountInformation(liquidatedUser);

        // 只在用户铸造了DSC后检查
        if (userDscMinted > 0) {
            uint256 healthFactor = dscEngine.getHealthFactor(liquidatedUser);
            // 用户要么健康(>= 1e18)，要么已经被完全清算(健康因子非常大)
            assert(healthFactor >= 1e18 || healthFactor == type(uint256).max);
        }
    }
}
