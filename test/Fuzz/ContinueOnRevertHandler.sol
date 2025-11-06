// SPDX-License-Identifier: MIT

pragma solidity ^0.8.20;

import {DeployDSC} from "script/DeployDSC.sol";
import {HelperConfig} from "script/HelperConfig.sol";
import {Test} from "forge-std/Test.sol";
import {DSCEngine} from "src/DSCEngine.sol";
import {DecentralizedStableCoin} from "src/DecentralizedStableCoin.sol";
import {ERC20Mock} from "test/Mock/ERC20Mock.sol";
import {MockV3Aggregator} from "test/Mock/MockV3Aggregator.sol";
import {console} from "forge-std/console.sol";

contract ContinueOnRevertHandler is Test {
    DSCEngine public dscEngine;
    DecentralizedStableCoin public dsc;
    MockV3Aggregator public ethUsdPriceFeed;
    MockV3Aggregator public btcUsdPriceFeed;
    ERC20Mock public weth;
    ERC20Mock public wbtc;

    uint96 public constant MAX_DEPOSIT_SIZE = type(uint96).max;

    constructor(DSCEngine _dscEngine, DecentralizedStableCoin _dsc) {
        dscEngine = _dscEngine;
        dsc = _dsc;

        address[] memory collateralTokens = dscEngine.getCollateralTokens();
        weth = ERC20Mock(collateralTokens[0]);
        wbtc = ERC20Mock(collateralTokens[1]);

        ethUsdPriceFeed = MockV3Aggregator(dscEngine.getCollateralTokenPriceFeed(address(weth)));
        btcUsdPriceFeed = MockV3Aggregator(dscEngine.getCollateralTokenPriceFeed(address(wbtc)));
    }

    // 用于追踪最大健康因子
    uint256 private constant MIN_HEALTH_FACTOR = 1e18;
    uint256 private constant LIQUIDATION_THRESHOLD = 50;

    function mintAndDepositCollateral(uint256 collateralSeed, uint256 amountCollateral) public {
        amountCollateral = bound(amountCollateral, 1, MAX_DEPOSIT_SIZE);
        ERC20Mock collateral = _getCollateralFromSeed(collateralSeed);
        collateral.mint(msg.sender, amountCollateral);

        vm.startPrank(msg.sender);
        collateral.approve(address(dscEngine), amountCollateral);
        dscEngine.depositCollateral(address(collateral), amountCollateral);
        vm.stopPrank();
    }

    function redeemCollateral(uint256 collateralSeed, uint256 amountCollateral) public {
        ERC20Mock collateral = _getCollateralFromSeed(collateralSeed);
        uint256 userCollateralBalance = dscEngine.getCollateralBalanceOfUser(msg.sender, address(collateral));

        if (userCollateralBalance == 0) {
            return;
        }
        amountCollateral = bound(amountCollateral, 1, userCollateralBalance);
        vm.startPrank(msg.sender);
        try dscEngine.redeemCollateral(address(collateral), amountCollateral) {
            emit log_named_uint("Successfully redeemed collateral amount", amountCollateral);
        } catch Error(string memory reason) {
            emit log_string(reason);
        }
        vm.stopPrank();
    }

    // 创建一个要被清算的用户
    address public userToBeLiquidated = address(1);

    function depositCollateralAndMintDsc(
        uint256 collateralSeed,
        uint256 amountCollateral,
        uint256 amountToMint,
        address onBehalfOf
    ) public {
        // 存入抵押品并铸造DSC，用于设置待清算的头寸
        amountCollateral = bound(amountCollateral, 1e18, MAX_DEPOSIT_SIZE);

        ERC20Mock collateral = _getCollateralFromSeed(collateralSeed);

        // 计算最大可以铸造的DSC数量（基于200%抵押率）
        uint256 collateralValueInUsd = dscEngine.getUsdValue(address(collateral), amountCollateral);
        uint256 maxDscToMint = (collateralValueInUsd * LIQUIDATION_THRESHOLD) / 100;

        // 限制铸造数量不超过最大值的95%以避免立即被清算
        amountToMint = bound(amountToMint, 1e18, (maxDscToMint * 95) / 100);

        collateral.mint(onBehalfOf, amountCollateral);

        vm.startPrank(onBehalfOf);
        collateral.approve(address(dscEngine), amountCollateral);

        try dscEngine.depositCollateralAndMintDsc(address(collateral), amountCollateral, amountToMint) {
            emit log_named_uint("Successfully deposited and minted DSC", amountToMint);
        } catch Error(string memory reason) {
            emit log_string(reason);
        }

        vm.stopPrank();
    }

    function updateCollateralPrice(uint256 collateralSeed, uint256 newPrice) public {
        // 确保新价格在合理范围内，避免极端价格导致系统崩溃
        // ETH: $100 - $10,000, BTC: $500 - $100,000
        int256 currentPrice;

        if (collateralSeed % 2 == 0) {
            // WETH价格范围: $100 - $10,000
            newPrice = bound(newPrice, 100e8, 10000e8);
            currentPrice = ethUsdPriceFeed.latestAnswer();

            // 避免价格变化过于剧烈（限制在当前价格的10%-1000%之间）
            uint256 minPrice = uint256(currentPrice) / 10;
            uint256 maxPrice = uint256(currentPrice) * 10;
            newPrice = bound(newPrice, minPrice, maxPrice);

            ethUsdPriceFeed.updateAnswer(int256(newPrice));
            emit log_named_uint("Updated ETH price to", newPrice);
        } else {
            // WBTC价格范围: $500 - $100,000
            newPrice = bound(newPrice, 500e8, 100000e8);
            currentPrice = btcUsdPriceFeed.latestAnswer();

            // 避免价格变化过于剧烈
            uint256 minPrice = uint256(currentPrice) / 10;
            uint256 maxPrice = uint256(currentPrice) * 10;
            newPrice = bound(newPrice, minPrice, maxPrice);

            btcUsdPriceFeed.updateAnswer(int256(newPrice));
            emit log_named_uint("Updated BTC price to", newPrice);
        }
    }

    function liquidate(uint256 collateralSeed, address userToLiquidate, uint256 debtToCover) public {
        // 获取DSC总供应量
        uint256 totalDscSupply = dsc.totalSupply();

        // 如果没有DSC被铸造，无法进行清算
        if (totalDscSupply == 0) {
            return;
        }

        // 获取被清算用户已经铸造的DSC数量
        (uint256 userDscMinted,) = dscEngine.getAccountInformation(userToLiquidate);

        // 如果用户没有铸造DSC，无法清算
        if (userDscMinted == 0) {
            return;
        }

        // 限制清算金额在合理范围内（用户铸造的DSC数量）
        debtToCover = bound(debtToCover, 1, userDscMinted);

        // 获取抵押品类型
        ERC20Mock collateral = _getCollateralFromSeed(collateralSeed);

        // 检查用户的健康因子
        uint256 userHealthFactor = dscEngine.getHealthFactor(userToLiquidate);

        // 如果用户健康因子良好，尝试降低价格使其可被清算
        if (userHealthFactor >= MIN_HEALTH_FACTOR) {
            // 降低抵押品价格50%
            if (collateralSeed % 2 == 0) {
                int256 currentPrice = ethUsdPriceFeed.latestAnswer();
                uint256 newPrice = uint256(currentPrice) * 50 / 100; // 降低50%
                ethUsdPriceFeed.updateAnswer(int256(newPrice));
            } else {
                int256 currentPrice = btcUsdPriceFeed.latestAnswer();
                uint256 newPrice = uint256(currentPrice) * 50 / 100; // 降低50%
                btcUsdPriceFeed.updateAnswer(int256(newPrice));
            }

            // 重新检查健康因子
            userHealthFactor = dscEngine.getHealthFactor(userToLiquidate);
        }

        // 如果健康因子仍然良好，无法清算
        if (userHealthFactor >= MIN_HEALTH_FACTOR) {
            return;
        }

        // 确保清算者有足够的DSC来进行清算
        uint256 liquidatorDscBalance = dsc.balanceOf(msg.sender);

        if (liquidatorDscBalance < debtToCover) {
            // 给清算者铸造足够的DSC（通过存入抵押品）
            uint256 collateralNeeded = dscEngine.getTokenAmountFromUsd(address(collateral), debtToCover * 3); // 300%抵押率

            collateral.mint(msg.sender, collateralNeeded);

            vm.startPrank(msg.sender);
            collateral.approve(address(dscEngine), collateralNeeded);

            try dscEngine.depositCollateralAndMintDsc(address(collateral), collateralNeeded, debtToCover) {
                // DSC铸造成功
            } catch {
                vm.stopPrank();
                return;
            }
            vm.stopPrank();
        }

        // 清算者需要先批准DSC转账
        vm.startPrank(msg.sender);
        dsc.approve(address(dscEngine), debtToCover);

        // 尝试清算
        try dscEngine.liquidate(address(collateral), userToLiquidate, debtToCover) {
            emit log_named_uint("Successfully liquidated debt amount", debtToCover);
            emit log_named_address("Liquidated user", userToLiquidate);
            emit log_named_uint("User new health factor", dscEngine.getHealthFactor(userToLiquidate));
        } catch Error(string memory reason) {
            emit log_string(reason);
        } catch {
            emit log_string("Liquidation failed with unknown error");
        }

        vm.stopPrank();
    }

    // 创建一个可被清算的头寸
    function createLiquidatablePosition(uint256 collateralSeed) public {
        // 存入足够的抵押品
        uint256 collateralAmount = 100e18; // 100个代币

        ERC20Mock collateral = _getCollateralFromSeed(collateralSeed);

        // 计算抵押品价值（使用当前价格）
        uint256 collateralValueInUsd = dscEngine.getUsdValue(address(collateral), collateralAmount);

        // 铸造接近最大允许值的DSC（80%的允许值，留有更多余地）
        uint256 maxDscAllowed = (collateralValueInUsd * LIQUIDATION_THRESHOLD) / 100;
        uint256 dscToMint = (maxDscAllowed * 80) / 100;

        // 为待清算用户创建头寸
        collateral.mint(userToBeLiquidated, collateralAmount);

        vm.startPrank(userToBeLiquidated);
        collateral.approve(address(dscEngine), collateralAmount);

        try dscEngine.depositCollateralAndMintDsc(address(collateral), collateralAmount, dscToMint) {
            emit log_named_uint("Created liquidatable position with DSC", dscToMint);
            emit log_named_uint("Initial health factor", dscEngine.getHealthFactor(userToBeLiquidated));
        } catch Error(string memory reason) {
            emit log_string(reason);
            vm.stopPrank();
            return;
        }

        vm.stopPrank();

        emit log_named_uint("Created position, health factor", dscEngine.getHealthFactor(userToBeLiquidated));
    }

    function _getCollateralFromSeed(uint256 collateralSeed) private view returns (ERC20Mock) {
        if (collateralSeed % 2 == 0) {
            return weth;
        } else {
            return wbtc;
        }
    }

    function callSummary() external view {
        console.log("Weth total deposited", weth.balanceOf(address(dscEngine)));
        console.log("Wbtc total deposited", wbtc.balanceOf(address(dscEngine)));
        console.log("Total supply of DSC", dsc.totalSupply());
    }
}
