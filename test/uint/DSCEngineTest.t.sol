// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test, console} from "forge-std/Test.sol";
import {DSCEngine} from "src/DSCEngine.sol";
import {DecentralizedStableCoin} from "src/DecentralizedStableCoin.sol";
import {HelperConfig} from "script/HelperConfig.sol";
import {ERC20Mock} from "test/Mock/ERC20Mock.sol";
import {MockV3Aggregator} from "test/Mock/MockV3Aggregator.sol";
import {DeployDSC} from "script/DeployDSC.sol";

contract DSCEngineTest is Test {
    DSCEngine public dscengine;
    DecentralizedStableCoin public dsc;
    HelperConfig public config;

    address public wethUsdPriceFeed;
    address public wbtcUsdPriceFeed;
    address public weth;
    address public wbtc;
    uint256 public deployerKey;

    address public user = makeAddr("user");
    address public LIQUIDATOR = makeAddr("liquidator");

    uint256 public constant STARTING_USER_BALANCE = 10 ether;
    address[] public tokenAddresses;
    address[] public feedAddresses;

    event CollateralRedeemed(address indexed redeemFrom, address indexed redeemTo, address token, uint256 amount);

    function setUp() public {
        DeployDSC deployer = new DeployDSC();
        (dsc, dscengine, config) = deployer.run();
        (wethUsdPriceFeed, wbtcUsdPriceFeed, weth, wbtc, deployerKey) = config.activeNetworkConfig();
        if (block.chainid != 11155111) {
            vm.deal(user, STARTING_USER_BALANCE);
        }
        ERC20Mock(weth).mint(user, STARTING_USER_BALANCE);
        ERC20Mock(wbtc).mint(user, STARTING_USER_BALANCE);
    }

    function testRevertsIfTokenLengthDoesntMatchFeedLength() public {
        tokenAddresses.push(weth);
        // tokenAddresses.push(wbtc);
        feedAddresses.push(wethUsdPriceFeed);
        feedAddresses.push(wbtcUsdPriceFeed);

        vm.expectRevert(DSCEngine.DSCEngine__TokenAndPriceFeedAddressesMustBeSameLength.selector);
        new DSCEngine(tokenAddresses, feedAddresses, address(dsc));
    }

    function testGetTokenAmountFromUsd() public view {
        // 理解换算逻辑：
        // 1. ETH价格 = 2000 USD/ETH (但Chainlink格式是 2000 * 10^8)
        // 2. 我们有 100 USD，想知道能买多少 ETH
        // 3. 计算：100 USD ÷ 2000 USD/ETH = 0.05 ETH

        uint256 usdAmount = 100 ether; // 100 USD (以wei为单位，即100 * 10^18)
        uint256 expectedWeth = 0.05 ether; // 期望结果：0.05 ETH
        uint256 amountWeth = dscengine.getTokenAmountFromUsd(weth, usdAmount);

        assertEq(amountWeth, expectedWeth);
    }

    function testUnderstandUnits() public view {
        // 让我们测试一些具体的例子来理解单位

        // 例子1: 2000 USD 应该等于 1 ETH (因为 1 ETH = 2000 USD)
        uint256 usd2000 = 2000 ether; // 2000 USD
        uint256 result1 = dscengine.getTokenAmountFromUsd(weth, usd2000);
        assertEq(result1, 1 ether); // 应该得到 1 ETH

        // 例子2: 1000 USD 应该等于 0.5 ETH
        uint256 usd1000 = 1000 ether; // 1000 USD
        uint256 result2 = dscengine.getTokenAmountFromUsd(weth, usd1000);
        assertEq(result2, 0.5 ether); // 应该得到 0.5 ETH

        // 例子3: 4000 USD 应该等于 2 ETH
        uint256 usd4000 = 4000 ether; // 4000 USD
        uint256 result3 = dscengine.getTokenAmountFromUsd(weth, usd4000);
        assertEq(result3, 2 ether); // 应该得到 2 ETH
    }

    ///////////////////////
    // depositCollateral Tests
    ///////////////////////

    function testRevertsIfCollateralZero() public {
        vm.startPrank(user);
        ERC20Mock(weth).approve(address(dscengine), STARTING_USER_BALANCE);

        vm.expectRevert(DSCEngine.DSCEngine__NeedsMoreThanZero.selector);
        dscengine.depositCollateral(weth, 0);
        vm.stopPrank();
    }

    function testRevertsWithUnapprovedCollateral() public {
        ERC20Mock randomToken = new ERC20Mock("Random", "RND", user, 100e18);
        vm.startPrank(user);
        vm.expectRevert(abi.encodeWithSelector(DSCEngine.DSCEngine__TokenNotAllowed.selector, address(randomToken)));
        dscengine.depositCollateral(address(randomToken), STARTING_USER_BALANCE);
        vm.stopPrank();
    }

    modifier depositedCollateral() {
        vm.startPrank(user);
        ERC20Mock(weth).approve(address(dscengine), STARTING_USER_BALANCE);
        dscengine.depositCollateral(weth, STARTING_USER_BALANCE);
        vm.stopPrank();
        _;
    }

    function testCanDepositCollateralWithoutMinting() public depositedCollateral {
        uint256 userBalance = dsc.balanceOf(user);
        assertEq(userBalance, 0);
    }

    function testCanDepositCollateralAndGetAccountInfo() public depositedCollateral {
        (uint256 totalDscMinted, uint256 collateralValueInUsd) = dscengine.getAccountInformation(user);
        uint256 expectedDepositedAmount = dscengine.getTokenAmountFromUsd(weth, collateralValueInUsd);
        assertEq(totalDscMinted, 0);
        assertEq(expectedDepositedAmount, STARTING_USER_BALANCE);
    }

    ///////////////////////
    // depositCollateralAndMintDsc Tests
    ///////////////////////

    function testRevertsIfMintedDscBreaksHealthFactor() public {
        (, int256 price,,,) = MockV3Aggregator(wethUsdPriceFeed).latestRoundData();
        uint256 amountToMint = (STARTING_USER_BALANCE * (uint256(price) * dscengine.getAdditionalFeedPrecision()))
            / dscengine.getPrecision();

        vm.startPrank(user);
        ERC20Mock(weth).approve(address(dscengine), STARTING_USER_BALANCE);

        uint256 expectedHealthFactor =
            dscengine.calculateHealthFactor(amountToMint, dscengine.getUsdValue(weth, STARTING_USER_BALANCE));
        vm.expectRevert(abi.encodeWithSelector(DSCEngine.DSCEngine__BreaksHealthFactor.selector, expectedHealthFactor));
        dscengine.depositCollateralAndMintDsc(weth, STARTING_USER_BALANCE, amountToMint);
        vm.stopPrank();
    }

    modifier depositedCollateralAndMintedDsc() {
        vm.startPrank(user);
        ERC20Mock(weth).approve(address(dscengine), STARTING_USER_BALANCE);
        dscengine.depositCollateralAndMintDsc(weth, STARTING_USER_BALANCE, 100 ether);
        vm.stopPrank();
        _;
    }

    function testCanMintWithDepositedCollateral() public depositedCollateralAndMintedDsc {
        uint256 userBalance = dsc.balanceOf(user);
        assertEq(userBalance, 100 ether);
    }

    ///////////////////////
    // mintDsc Tests
    ///////////////////////

    function testRevertsIfMintFails() public {
        // 设置一个mock DSC合约来测试mint失败的情况
        MockFailedMintDSC mockDsc = new MockFailedMintDSC();
        tokenAddresses = [weth];
        feedAddresses = [wethUsdPriceFeed];
        address owner = msg.sender;
        vm.prank(owner);
        DSCEngine mockDsce = new DSCEngine(tokenAddresses, feedAddresses, address(mockDsc));
        mockDsc.transferOwnership(address(mockDsce));

        // 安排场景使铸币失败
        vm.startPrank(user);
        ERC20Mock(weth).approve(address(mockDsce), STARTING_USER_BALANCE);

        vm.expectRevert(DSCEngine.DSCEngine__MintFailed.selector);
        mockDsce.depositCollateralAndMintDsc(weth, STARTING_USER_BALANCE, 100 ether);
        vm.stopPrank();
    }

    function testRevertsIfMintAmountIsZero() public {
        vm.startPrank(user);
        ERC20Mock(weth).approve(address(dscengine), STARTING_USER_BALANCE);
        dscengine.depositCollateralAndMintDsc(weth, STARTING_USER_BALANCE, 100 ether);

        vm.expectRevert(DSCEngine.DSCEngine__NeedsMoreThanZero.selector);
        dscengine.mintDsc(0);
        vm.stopPrank();
    }

    function testRevertsIfMintAmountBreaksHealthFactor() public depositedCollateral {
        // 计算会破坏健康因子的铸币数量
        (, int256 price,,,) = MockV3Aggregator(wethUsdPriceFeed).latestRoundData();
        uint256 amountToMint = (STARTING_USER_BALANCE * (uint256(price) * dscengine.getAdditionalFeedPrecision()))
            / dscengine.getPrecision();

        vm.startPrank(user);
        uint256 expectedHealthFactor =
            dscengine.calculateHealthFactor(amountToMint, dscengine.getUsdValue(weth, STARTING_USER_BALANCE));
        vm.expectRevert(abi.encodeWithSelector(DSCEngine.DSCEngine__BreaksHealthFactor.selector, expectedHealthFactor));
        dscengine.mintDsc(amountToMint);
        vm.stopPrank();
    }

    function testCanMintDsc() public depositedCollateral {
        vm.prank(user);
        dscengine.mintDsc(100 ether);

        uint256 userBalance = dsc.balanceOf(user);
        assertEq(userBalance, 100 ether);
    }

    ///////////////////////
    // burnDsc Tests
    ///////////////////////

    function testRevertsIfBurnAmountIsZero() public {
        vm.startPrank(user);
        ERC20Mock(weth).approve(address(dscengine), STARTING_USER_BALANCE);
        dscengine.depositCollateralAndMintDsc(weth, STARTING_USER_BALANCE, 100 ether);

        vm.expectRevert(DSCEngine.DSCEngine__NeedsMoreThanZero.selector);
        dscengine.burnDsc(0);
        vm.stopPrank();
    }

    function testCantBurnMoreThanUserHas() public {
        vm.prank(user);
        vm.expectRevert();
        dscengine.burnDsc(1);
    }

    function testCanBurnDsc() public depositedCollateralAndMintedDsc {
        vm.startPrank(user);
        dsc.approve(address(dscengine), 100 ether);
        dscengine.burnDsc(100 ether);
        vm.stopPrank();

        uint256 userBalance = dsc.balanceOf(user);
        assertEq(userBalance, 0);
    }

    ///////////////////////
    // redeemCollateral Tests
    ///////////////////////

    function testRevertsIfRedeemAmountIsZero() public {
        vm.startPrank(user);
        ERC20Mock(weth).approve(address(dscengine), STARTING_USER_BALANCE);
        dscengine.depositCollateralAndMintDsc(weth, STARTING_USER_BALANCE, 100 ether);

        vm.expectRevert(DSCEngine.DSCEngine__NeedsMoreThanZero.selector);
        dscengine.redeemCollateral(weth, 0);
        vm.stopPrank();
    }

    function testCanRedeemCollateral() public depositedCollateral {
        vm.startPrank(user);
        dscengine.redeemCollateral(weth, STARTING_USER_BALANCE);
        uint256 userBalance = ERC20Mock(weth).balanceOf(user);
        assertEq(userBalance, STARTING_USER_BALANCE);
        vm.stopPrank();
    }

    function testEmitCollateralRedeemedWithCorrectArgs() public depositedCollateral {
        vm.expectEmit(true, true, true, true, address(dscengine));
        emit CollateralRedeemed(user, user, weth, STARTING_USER_BALANCE);
        vm.startPrank(user);
        dscengine.redeemCollateral(weth, STARTING_USER_BALANCE);
        vm.stopPrank();
    }

    ///////////////////////
    // redeemCollateralForDsc Tests
    ///////////////////////

    function testMustRedeemMoreThanZero() public depositedCollateralAndMintedDsc {
        vm.startPrank(user);
        dsc.approve(address(dscengine), 100 ether);
        vm.expectRevert(DSCEngine.DSCEngine__NeedsMoreThanZero.selector);
        dscengine.redeemCollateralForDsc(weth, 0, 100 ether);
        vm.stopPrank();
    }

    function testCanRedeemDepositedCollateral() public {
        vm.startPrank(user);
        ERC20Mock(weth).approve(address(dscengine), STARTING_USER_BALANCE);
        dscengine.depositCollateralAndMintDsc(weth, STARTING_USER_BALANCE, 100 ether);
        dsc.approve(address(dscengine), 100 ether);
        dscengine.redeemCollateralForDsc(weth, STARTING_USER_BALANCE, 100 ether);
        vm.stopPrank();

        uint256 userBalance = dsc.balanceOf(user);
        assertEq(userBalance, 0);
    }

    ////////////////////////
    // healthFactor Tests //
    ////////////////////////

    function testProperlyReportsHealthFactor() public depositedCollateralAndMintedDsc {
        uint256 expectedHealthFactor = 100 ether;
        uint256 healthFactor = dscengine.getHealthFactor(user);
        // $100 minted with $20,000 collateral at 50% liquidation threshold
        // means that we must have $200 collatareral at all times.
        // 20,000 * 0.5 = 10,000
        // 10,000 / 100 = 100 health factor
        assertEq(healthFactor, expectedHealthFactor);
    }

    function testHealthFactorCanGoBelowOne() public depositedCollateralAndMintedDsc {
        int256 ethUsdUpdatedPrice = 18e8; // 1 ETH = $18
        // Rememeber, we need $200 at all times if we have $100 of debt

        MockV3Aggregator(wethUsdPriceFeed).updateAnswer(ethUsdUpdatedPrice);

        uint256 userHealthFactor = dscengine.getHealthFactor(user);
        // 180*50 (LIQUIDATION_THRESHOLD) / 100 (LIQUIDATION_PRECISION) / 100 (PRECISION) = 90 / 100 (totalDscMinted) = 0.9
        assert(userHealthFactor == 0.9 ether);
    }

    ///////////////////////
    // Liquidation Tests //
    ///////////////////////

    function testCantLiquidateGoodHealthFactor() public depositedCollateralAndMintedDsc {
        ERC20Mock(weth).mint(LIQUIDATOR, 100 ether);

        vm.startPrank(LIQUIDATOR);
        ERC20Mock(weth).approve(address(dscengine), 100 ether);
        dscengine.depositCollateralAndMintDsc(weth, 100 ether, 100 ether);
        dsc.approve(address(dscengine), 100 ether);

        vm.expectRevert(DSCEngine.DSCEngine__HealthFactorOk.selector);
        dscengine.liquidate(weth, user, 100 ether);
        vm.stopPrank();
    }

    modifier liquidated() {
        vm.startPrank(user);
        ERC20Mock(weth).approve(address(dscengine), STARTING_USER_BALANCE);
        dscengine.depositCollateralAndMintDsc(weth, STARTING_USER_BALANCE, 100 ether);
        vm.stopPrank();
        int256 ethUsdUpdatedPrice = 18e8; // 1 ETH = $18

        MockV3Aggregator(wethUsdPriceFeed).updateAnswer(ethUsdUpdatedPrice);
        uint256 userHealthFactor = dscengine.getHealthFactor(user);

        ERC20Mock(weth).mint(LIQUIDATOR, 100 ether);

        vm.startPrank(LIQUIDATOR);
        ERC20Mock(weth).approve(address(dscengine), 100 ether);
        dscengine.depositCollateralAndMintDsc(weth, 100 ether, 100 ether);
        dsc.approve(address(dscengine), 100 ether);
        dscengine.liquidate(weth, user, 100 ether); // 我们覆盖了全部债务
        vm.stopPrank();
        _;
    }

    function testLiquidationPayoutIsCorrect() public liquidated {
        uint256 liquidatorWethBalance = ERC20Mock(weth).balanceOf(LIQUIDATOR);
        uint256 expectedWeth = dscengine.getTokenAmountFromUsd(weth, 100 ether)
            + (dscengine.getTokenAmountFromUsd(weth, 100 ether) / dscengine.getLiquidationBonus());
        uint256 hardCodedExpected = 6111111111111111110;
        assertEq(liquidatorWethBalance, hardCodedExpected);
        assertEq(liquidatorWethBalance, expectedWeth);
    }

    function testUserStillHasSomeEthAfterLiquidation() public liquidated {
        // 获取用户还剩多少WETH
        uint256 amountLiquidated = dscengine.getTokenAmountFromUsd(weth, 100 ether)
            + (dscengine.getTokenAmountFromUsd(weth, 100 ether) / dscengine.getLiquidationBonus());

        uint256 usdAmountLiquidated = dscengine.getUsdValue(weth, amountLiquidated);
        uint256 expectedUserCollateralValueInUsd =
            dscengine.getUsdValue(weth, STARTING_USER_BALANCE) - (usdAmountLiquidated);

        (, uint256 userCollateralValueInUsd) = dscengine.getAccountInformation(user);
        uint256 hardCodedExpectedValue = 70000000000000000020;
        assertEq(userCollateralValueInUsd, expectedUserCollateralValueInUsd);
        assertEq(userCollateralValueInUsd, hardCodedExpectedValue);
    }

    function testLiquidatorTakesOnUsersDebt() public liquidated {
        (uint256 liquidatorDscMinted,) = dscengine.getAccountInformation(LIQUIDATOR);
        assertEq(liquidatorDscMinted, 100 ether);
    }

    function testUserHasNoMoreDebt() public liquidated {
        (uint256 userDscMinted,) = dscengine.getAccountInformation(user);
        assertEq(userDscMinted, 0);
    }

    ///////////////////////////////////
    // View & Pure Function Tests //
    //////////////////////////////////

    function testGetCollateralTokenPriceFeed() public {
        address priceFeed = dscengine.getCollateralTokenPriceFeed(weth);
        assertEq(priceFeed, wethUsdPriceFeed);
    }

    function testGetCollateralTokens() public {
        address[] memory collateralTokens = dscengine.getCollateralTokens();
        assertEq(collateralTokens[0], weth);
    }

    function testGetMinHealthFactor() public {
        uint256 minHealthFactor = dscengine.getMinHealthFactor();
        assertEq(minHealthFactor, 1e18);
    }

    function testGetLiquidationThreshold() public {
        uint256 liquidationThreshold = dscengine.getLiquidationThreshold();
        assertEq(liquidationThreshold, 50);
    }

    function testGetAccountCollateralValueFromInformation() public depositedCollateral {
        (, uint256 collateralValue) = dscengine.getAccountInformation(user);
        uint256 expectedCollateralValue = dscengine.getUsdValue(weth, STARTING_USER_BALANCE);
        assertEq(collateralValue, expectedCollateralValue);
    }

    function testGetCollateralBalanceOfUser() public {
        vm.startPrank(user);
        ERC20Mock(weth).approve(address(dscengine), STARTING_USER_BALANCE);
        dscengine.depositCollateral(weth, STARTING_USER_BALANCE);
        vm.stopPrank();
        uint256 collateralBalance = dscengine.getCollateralBalanceOfUser(user, weth);
        assertEq(collateralBalance, STARTING_USER_BALANCE);
    }

    function testGetAccountCollateralValue() public {
        vm.startPrank(user);
        ERC20Mock(weth).approve(address(dscengine), STARTING_USER_BALANCE);
        dscengine.depositCollateral(weth, STARTING_USER_BALANCE);
        vm.stopPrank();
        uint256 collateralValue = dscengine.getAccountCollateralValue(user);
        uint256 expectedCollateralValue = dscengine.getUsdValue(weth, STARTING_USER_BALANCE);
        assertEq(collateralValue, expectedCollateralValue);
    }

    function testGetDsc() public {
        address dscAddress = dscengine.getDsc();
        assertEq(dscAddress, address(dsc));
    }

    function testLiquidationPrecision() public {
        uint256 expectedLiquidationPrecision = 100;
        uint256 actualLiquidationPrecision = dscengine.getLiquidationPrecision();
        assertEq(actualLiquidationPrecision, expectedLiquidationPrecision);
    }
}

// Mocks for testing specific scenarios
contract MockFailedMintDSC is DecentralizedStableCoin {
    function mint(address, uint256) external override onlyOwner returns (bool) {
        return false;
    }
}

contract MockFailedTransferERC20 is ERC20Mock {
    constructor() ERC20Mock("Mock", "MCK", msg.sender, 0) {}

    function transfer(address, uint256) public pure override returns (bool) {
        return false;
    }
}

contract MockMoreDebtDSC is DecentralizedStableCoin {
    address mockAggregator;

    constructor(address _mockAggregator) {
        mockAggregator = _mockAggregator;
    }

    function getAccountCollateralValue(address /*user*/ ) public pure returns (uint256) {
        // 返回一个会导致健康因子不改善的值
        return 1;
    }
}
