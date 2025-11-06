# Decentralized Stablecoin (DSC) 🪙

一个去中心化的、算法稳定币系统，使用超额抵押机制，灵感来自 MakerDAO 的 DAI。

[![Foundry](https://img.shields.io/badge/Built%20with-Foundry-blue)](https://book.getfoundry.sh/)
[![Solidity](https://img.shields.io/badge/Solidity-^0.8.20-green)](https://soliditylang.org/)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)

## 📋 目录

- [项目概述](#项目概述)
- [核心特性](#核心特性)
- [系统架构](#系统架构)
- [安装与部署](#安装与部署)
- [使用指南](#使用指南)
- [测试](#测试)
- [安全性](#安全性)
- [常见问题](#常见问题)

## 项目概述

DSC (Decentralized Stablecoin) 是一个完全去中心化的稳定币协议，旨在维持 1:1 的美元锚定。

### 主要属性

- **锚定机制**: 1 DSC = 1 USD
- **稳定性**: 算法驱动
- **抵押类型**: 外生（WETH & WBTC）
- **铸币方式**: 去中心化
- **抵押率**: 200% (50% 清算阈值)

### 系统特点

✅ **超额抵押**: 要求 200% 的抵押率，确保系统稳定性  
✅ **多资产支持**: 支持 WETH 和 WBTC 作为抵押品  
✅ **自动清算**: 健康因子低于 1 时触发清算  
✅ **价格预言机**: 使用 Chainlink 获取实时价格  
✅ **清算激励**: 清算者获得 10% 奖励

## 核心特性

### 1. 抵押品管理

```solidity
// 存入 WETH 作为抵押品
dscEngine.depositCollateral(wethAddress, amount);

// 赎回抵押品（需满足健康因子要求）
dscEngine.redeemCollateral(wethAddress, amount);
```

### 2. 稳定币操作

```solidity
// 铸造 DSC
dscEngine.mintDsc(amountDscToMint);

// 销毁 DSC
dscEngine.burnDsc(amount);

// 组合操作：一次性存款并铸造
dscEngine.depositCollateralAndMintDsc(wethAddress, collateralAmount, dscAmount);
```

### 3. 清算机制

```solidity
// 清算不健康仓位，获得 10% 奖励
dscEngine.liquidate(collateralAddress, userToLiquidate, debtToCover);
```

### 4. 健康因子计算

```
健康因子 = (抵押品价值 × 清算阈值) / DSC 铸造量

清算阈值: 50%
最小健康因子: 1.0
健康因子 < 1.0 → 可被清算
```

## 系统架构

```
┌─────────────────────────────────────────────────────────────┐
│                    Decentralized Stablecoin                  │
└─────────────────────────────────────────────────────────────┘
                              │
                              │
        ┌─────────────────────┴─────────────────────┐
        │                                           │
        ▼                                           ▼
┌──────────────────┐                      ┌──────────────────┐
│   DSCEngine.sol   │                      │DecentralizedStableCoin.sol│
│                  │                      │                  │
│ - 抵押品管理      │                      │ - ERC20 代币      │
│ - 铸币/销毁       │◄────────────────────►│ - 铸币控制        │
│ - 清算逻辑        │                      │ - 所有权管理      │
│ - 健康因子检查    │                      │                  │
└──────────────────┘                      └──────────────────┘
        │
        │
        ▼
┌──────────────────┐
│  Chainlink       │
│  Price Feeds     │
│                  │
│ - ETH/USD        │
│ - BTC/USD        │
└──────────────────┘
```

### 核心合约

#### DSCEngine.sol

主引擎合约，负责：

- 管理用户抵押品
- 处理 DSC 铸造和销毁
- 执行清算逻辑
- 维护系统健康

**主要函数：**

```solidity
// 存入抵押品
function depositCollateral(address tokenCollateralAddress, uint256 amountCollateral) external

// 铸造 DSC
function mintDsc(uint256 amountDscToMint) external

// 一次性存入抵押品并铸造 DSC
function depositCollateralAndMintDsc(
    address tokenCollateralAddress,
    uint256 amountCollateral,
    uint256 amountDscToMint
) external

// 赎回抵押品
function redeemCollateral(address tokenCollateralAddress, uint256 amountCollateral) external

// 销毁 DSC
function burnDsc(uint256 amount) external

// 赎回抵押品并销毁 DSC
function redeemCollateralForDsc(
    address tokenCollateralAddress,
    uint256 amountCollateral,
    uint256 amountDscToBurn
) external

// 清算不健康的仓位
function liquidate(address collateral, address user, uint256 debtToCover) external

// 获取用户健康因子
function getHealthFactor(address user) external view returns (uint256)

// 获取账户信息
function getAccountInformation(address user) external view
    returns (uint256 totalDscMinted, uint256 collateralValueInUsd)
```

#### DecentralizedStableCoin.sol

ERC20 稳定币合约：

- 标准 ERC20 功能
- 只有所有者（DSCEngine）可以铸造
- 任何人可以销毁自己的代币

#### OracleLib.sol

预言机辅助库：

- 检查 Chainlink 价格数据有效性
- 防止使用过期价格（超时 3 小时）

## 安装与部署

### 前置要求

```bash
# 安装 Foundry
curl -L https://foundry.paradigm.xyz | bash
foundryup
```

### 安装依赖

```bash
# 克隆仓库
git clone https://github.com/your-username/foundry-defi-stablecoin.git
cd foundry-defi-stablecoin

# 安装依赖
forge install

# 编译合约
forge build
```

### 部署到本地网络

```bash
# 启动本地 Anvil 节点
anvil

# 在新终端中部署
forge script script/DeployDSC.sol --rpc-url http://localhost:8545 --private-key <YOUR_PRIVATE_KEY> --broadcast
```

### 部署到测试网

```bash
# 设置环境变量
export SEPOLIA_RPC_URL=your_sepolia_rpc_url
export PRIVATE_KEY=your_private_key
export ETHERSCAN_API_KEY=your_etherscan_api_key

# 部署到 Sepolia
forge script script/DeployDSC.sol --rpc-url $SEPOLIA_RPC_URL --private-key $PRIVATE_KEY --broadcast --verify
```

## 使用指南

### 完整流程示例

#### 1. 存入抵押品并铸造 DSC

```solidity
// 批准 DSCEngine 使用你的 WETH
IERC20(wethAddress).approve(dscEngineAddress, 10 ether);

// 存入 10 WETH 并铸造 5000 DSC
dscEngine.depositCollateralAndMintDsc(
    wethAddress,
    10 ether,      // 10 WETH
    5000 ether     // 5000 DSC
);
```

#### 2. 检查健康因子

```solidity
uint256 healthFactor = dscEngine.getHealthFactor(userAddress);
// healthFactor >= 1e18 → 安全
// healthFactor < 1e18 → 可能被清算
```

#### 3. 赎回抵押品

```solidity
// 批准销毁 DSC
dsc.approve(dscEngineAddress, 2500 ether);

// 销毁 DSC 并赎回抵押品
dscEngine.redeemCollateralForDsc(
    wethAddress,
    5 ether,       // 赎回 5 WETH
    2500 ether     // 销毁 2500 DSC
);
```

#### 4. 清算不健康仓位（作为清算者）

```solidity
// 批准使用 DSC 进行清算
dsc.approve(dscEngineAddress, debtToCover);

// 清算用户，获得 10% 奖励
dscEngine.liquidate(
    wethAddress,
    userToLiquidate,
    debtToCover
);
```

### 计算示例

假设 ETH 价格 = $2000:

```
用户存入: 10 ETH
抵押品价值: 10 ETH × $2,000 = $20,000

最多可铸造:
$20,000 × 50% = $10,000 DSC

铸造 5,000 DSC 的情况:
健康因子 = ($20,000 × 0.5) / $5,000 = 2.0 ✅ 安全

ETH 价格跌至 $1,100:
健康因子 = ($11,000 × 0.5) / $5,000 = 1.1 ⚠️ 接近清算

ETH 价格跌至 $900:
健康因子 = ($9,000 × 0.5) / $5,000 = 0.9 ❌ 可被清算
```

## 测试

### 运行测试

```bash
# 运行所有测试
forge test

# 运行单元测试（详细输出）
forge test --match-path test/uint/DSCEngineTest.t.sol -vv

# 运行模糊测试
forge test --match-path test/Fuzz/ContinueOnRevertInvariants.sol -vvv

# 测试覆盖率
forge coverage --report summary
```

### 测试统计

```
✅ 单元测试: 37 个测试 (100% 通过)
✅ DSCEngine.sol: 94.07% 行覆盖率, 100% 函数覆盖率
✅ 模糊测试: 不变量测试用于协议健壮性验证
```

### 测试类别

| 类别            | 数量 | 说明                    |
| --------------- | ---- | ----------------------- |
| 构造函数测试    | 1    | 验证初始化参数          |
| 存款测试        | 5    | 测试抵押品存入逻辑      |
| 铸币测试        | 6    | 测试 DSC 铸造和健康因子 |
| 销毁测试        | 3    | 测试 DSC 销毁功能       |
| 赎回测试        | 4    | 测试抵押品赎回          |
| 清算测试        | 6    | 测试清算机制和奖励      |
| 健康因子测试    | 2    | 测试健康因子计算        |
| Getter 函数测试 | 10   | 测试视图函数            |

## 安全性

### 已实施的安全措施

✅ **重入保护**: 使用 OpenZeppelin ReentrancyGuard  
✅ **访问控制**: 只有 DSCEngine 可以铸造 DSC  
✅ **价格验证**: 检查 Chainlink 价格时效性  
✅ **健康因子检查**: 每次操作后验证仓位健康  
✅ **零地址/零数量检查**: 防止无效操作

### 已知限制

⚠️ **价格预言机依赖**: 依赖 Chainlink，存在中心化风险  
⚠️ **抵押品类型**: 目前仅支持 WETH 和 WBTC  
⚠️ **清算机制**: 需要外部清算者主动参与  
⚠️ **无治理**: 当前版本无法升级参数

### 审计状态

🔴 **本合约尚未经过专业审计，请勿在主网使用真实资金！**

建议在生产环境使用前：

- 进行全面的安全审计
- 进行压力测试
- 设置时间锁
- 实施多签控制

## 项目结构

```
foundry-defi-stablecoin/
├── src/
│   ├── DSCEngine.sol              # 主引擎合约
│   ├── DecentralizedStableCoin.sol # ERC20 稳定币
│   └── libraries/
│       └── OracleLib.sol          # 预言机辅助库
├── script/
│   ├── DeployDSC.sol              # 部署脚本
│   └── HelperConfig.sol           # 网络配置
├── test/
│   ├── uint/
│   │   └── DSCEngineTest.t.sol    # 单元测试 (37 tests)
│   ├── Fuzz/
│   │   ├── ContinueOnRevertHandler.sol
│   │   ├── ContinueOnRevertInvariants.sol
│   │   └── LiquidationInvariants.t.sol
│   └── Mock/
│       ├── ERC20Mock.sol
│       └── MockV3Aggregator.sol
└── foundry.toml                   # Foundry 配置
```

## 常见问题

### Q: 为什么需要 200% 的抵押率？

A: 200% 抵押率提供足够安全缓冲。即使抵押品价格下跌 50%，系统仍保持 100% 抵押率。

### Q: 清算奖励是多少？

A: 清算者获得 10% 奖励，激励及时清算不健康仓位。

### Q: 支持哪些抵押品？

A: 目前支持 WETH 和 WBTC。可通过升级添加更多抵押品。

### Q: 如何防止价格操纵？

A: 使用 Chainlink 去中心化预言机网络，并验证价格时效性（3 小时超时）。

### Q: 可以部分清算吗？

A: 可以！清算者可选择清算部分债务，用户保留剩余抵押品。

## 技术栈

- **开发框架**: Foundry
- **智能合约语言**: Solidity ^0.8.20
- **价格预言机**: Chainlink
- **测试框架**: Forge
- **依赖**: OpenZeppelin Contracts, Chainlink Brownie Contracts

## 资源链接

- [Foundry 文档](https://book.getfoundry.sh/)
- [Chainlink 价格馈送](https://docs.chain.link/data-feeds)
- [OpenZeppelin 合约](https://docs.openzeppelin.com/contracts/)
- [MakerDAO 文档](https://docs.makerdao.com/)

## Gas 优化

本项目实施了多项 Gas 优化：

1. **批量操作**: `depositCollateralAndMintDsc` 和 `redeemCollateralForDsc`
2. **缓存存储变量**: 减少 SLOAD 操作
3. **短路逻辑**: 优先检查失败条件
4. **紧凑存储**: 优化状态变量布局

## 更新日志

### v1.0.0 (2024-11-06)

- ✅ 初始版本发布
- ✅ 实现核心功能：存款、铸币、赎回、清算
- ✅ 集成 Chainlink 预言机
- ✅ 完成 37 个单元测试（100% 通过）
- ✅ 实现模糊测试和不变量测试
- ✅ 达到 94% 的 DSCEngine 测试覆盖率

## 致谢

本项目灵感来自：

- MakerDAO 的 DAI 稳定币
- Cyfrin Updraft 智能合约课程
- Patrick Collins 的教学

## 许可证

MIT License - 详见 LICENSE 文件

---

## 🔒 免责声明

**⚠️ 本项目仅用于教育和学习目的。**

使用前请确保：

1. 充分理解智能合约代码
2. 在测试网上充分测试
3. 进行专业安全审计
4. 不要投入无法承受损失的资金

**作者不对使用本代码造成的任何损失负责。**

---

Made with ❤️ by DeFi Developers

如有问题或建议，请开启 Issue 或 Pull Request！
