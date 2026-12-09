# CyberTemple Protocol — Smart Contracts & Foundry Verification Suite

**Official Web Application:** [https://cybertemple.io/](https://cybertemple.io/)  
**Decentralized ENS / IPFS Gateway:** [https://cybertemple.eth.limo/](https://cybertemple.eth.limo/)  
**Protocol Documentation & Whitepaper:** [How It Works](https://cybertemple.io/how-it-works/) · [Transparency & Trust Model](https://cybertemple.io/transparency/) · [Contract Registry](https://cybertemple.io/contracts/) · [78-Card Cyber-Zen Tarot Directory](https://cybertemple.io/oracle/) · [FAQ](https://cybertemple.io/faq/)  
**Structured Protocol Summaries:** [`llms.txt`](https://cybertemple.io/llms.txt) · [`llms-full.txt`](https://cybertemple.io/llms-full.txt)

---

## Overview

**CyberTemple** is a provably fair cross-chain blockchain raffle and Cyber-Zen onchain sanctuary spanning **Ethereum Mainnet** (ownership trust layer) and **Base + Arbitrum One** (low-gas execution layers).

Rather than relying on off-chain servers, private databases, or privileged keeper bots, CyberTemple coordinates every round directly through public smart contracts:

1. **Ethereum L1 Ownership Trust Layer ([`cybertemple.sol`](./cybertemple.sol))**:
   - Fixed collection of **10,000 Monk ERC-721 NFTs** (`Token ID 1–10000`).
   - Enforces a strict **one-NFT-per-wallet** invariant inside `_update` to resist single-wallet hoarding while keeping secondary-market transfers permissionless.
   - Enables holders to inscribe immutable onchain blessings/slogans (`writeSlogan`) directly onto Ethereum storage.
2. **LayerZero V2 Cross-Chain Ownership Mirror ([`contracts/OwnerMirrorSyncModule.sol`](./contracts/OwnerMirrorSyncModule.sol))**:
   - Broadcasts verified L1 `ownerOf(tokenId)` snapshots (`abi.encode(0, tokenId, owner, sendNonce)`) to Base and Arbitrum via LayerZero V2.
   - Updating L2 `tokenOwnerMirror` is user-triggered and non-custodial: if an L1 transfer occurs on a secondary market without an L2 sync, prior L2 round rewards remain claimable by the recorded mirror beneficiary until synchronized.
3. **Base & Arbitrum L2 Provably Fair Rounds ([`CyberTempleDonations.sol`](./CyberTempleDonations.sol))**:
   - Coordinates `1..10,000` Monk IDs per round across independent Base and Arbitrum pools.
   - Uses **Chainlink VRF v2.5** verifiable randomness to select the winning Monk ID weighted by donated units.
   - Allocates **90%** of each round's donation pool to onchain reward distribution (winning Monk supporters + mirrored NFT holder / fallback paths) and **10%** to protocol operations, with voluntary `topUpCarryOver` support for returning surplus to future rounds.
   - Includes **bot-free permissionless recovery**: if a pending VRF request exceeds its timeout window without fulfillment, any public caller can trigger the contract's deterministic retry/recovery lifecycle so funds are never permanently locked by an offline operator.

---

## Production Mainnet Contract Registry

> **Anti-Phishing Notice:** Always compare all 42 hexadecimal characters of a contract address on the official block explorer and confirm your wallet is connected to the intended network (`Ethereum`, `Base`, or `Arbitrum One`) before signing any transaction. Official web interfaces are served exclusively at [`https://cybertemple.io`](https://cybertemple.io/) and [`https://cybertemple.eth.limo`](https://cybertemple.eth.limo/).

| Network | Chain ID | Contract / Role | Mainnet Address | Deploy Block | Chainlink VRF v2.5 Subscription ID |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Ethereum** | `1` | `CyberTemple` — ERC-721 Monk NFT & L1 Owner-Sync Sender | [`0x10E4c5372c4ec298DfC62caF7d1c2826a7E0B6C3`](https://etherscan.io/address/0x10E4c5372c4ec298DfC62caF7d1c2826a7E0B6C3) | `25,360,127` | N/A |
| **Base** | `8453` | `CyberTempleDonations` — L2 Rounds, VRF Settlement & Claims | [`0xeB1ed6A08f0b5B2D0F8c9Bf59a709724Afb722E6`](https://basescan.org/address/0xeB1ed6A08f0b5B2D0F8c9Bf59a709724Afb722E6) | `47,596,911` | `23727093601249171064293419895154375795114731829270869307648413283655113293111` |
| **Arbitrum One** | `42161` | `CyberTempleDonations` — L2 Rounds, VRF Settlement & Claims | [`0xf27D50AeFa26c43A98Fa9bceAEDDD8DE4A30836e`](https://arbiscan.io/address/0xf27D50AeFa26c43A98Fa9bceAEDDD8DE4A30836e) | `475,564,352` | `76581714941238331768160035708390348930510642838267292453887356462367935787401` |

### Governance Multisig Verification

Both production L2 donation contracts expose `multisigAddress()` onchain (`0x686EA1196a7c809F73A7a9Df0DEDeF13C252a527` on [Base](https://basescan.org/address/0x686EA1196a7c809F73A7a9Df0DEDeF13C252a527) and [Arbitrum One](https://arbiscan.io/address/0x686EA1196a7c809F73A7a9Df0DEDeF13C252a527)). Always read live role getters (`multisigAddress`, `devAddress`, VRF config, LayerZero peer config, and round snapshots) directly from the blockchain—see the [Contract Verification Checklist](https://cybertemple.io/contracts/#verify-contract) and [Transparency & Governance Model](https://cybertemple.io/transparency/).

---

## Repository Layout

```text
cybertemple-protocol/
├── cybertemple.sol                      # Ethereum L1 ERC-721 Monk NFT (1-per-wallet, slogans, sync entry)
├── CyberTempleDonations.sol             # Base & Arbitrum L2 donation rounds, Chainlink VRF v2.5 & claims
├── contracts/
│   ├── OwnerMirrorSyncModule.sol        # Upgradeable LayerZero V2 owner-mirror sender module
│   └── interfaces/                      # Minimal Chainlink VRF v2.5 & LayerZero V2 endpoint interfaces
├── test/
│   ├── unit/                            # L1 NFT, L2 donations/claims, multisig & LayerZero unit tests
│   ├── integration/                     # End-to-end L1 -> LayerZero -> L2 & VRF settlement tests
│   ├── fuzz/                            # Property-based fuzz tests (256 runs default)
│   ├── invariant/                       # Stateful accounting & solvency invariant tests (128x64 default)
│   ├── events/                          # Onchain event emission & indexing verification
│   ├── cheatcodes/                      # Edge-case timestamp, window expiry & revert guards
│   ├── gas/                             # Gas profiling benchmarks
│   ├── fork/                            # Optional read-only live RPC fork sanity checks
│   ├── mocks/                           # Local VRF v2.5 coordinator & LayerZero endpoint test doubles
│   └── utils/                           # Self-contained Foundry test harnesses
├── foundry.toml                         # Exact compiler profile (solc 0.8.34, via_ir, optimizer_runs = 1)
├── SECURITY.md                          # Trust boundaries, anti-phishing policy & vulnerability disclosure
└── LICENSE                              # Source verification permissions & trademark reservation
```

---

## Reproducible Build & Foundry Verification

### Prerequisites

- [Foundry (`forge`)](https://book.getfoundry.sh/getting-started/installation) supporting `solc 0.8.34`
- [Node.js](https://nodejs.org/) `>= 20` (used solely to install pinned OpenZeppelin v4.9.3 and v5.6.x Solidity libraries into `node_modules/`)

### 1. Install Solidity Dependencies

```bash
npm install
```

### 2. Compile Contracts

```bash
forge build
```

Compiler settings in [`foundry.toml`](./foundry.toml) match production parameters (`solc_version = "0.8.34"`, `via_ir = true`, `optimizer = true`, `optimizer_runs = 1`, `bytecode_hash = "none"`, `cbor_metadata = false`).

### 3. Run the Verification Test Suite

```bash
# Run all unit, integration, fuzz, invariant, event, cheatcode, and gas suites
forge test -vv

# Run individual verification categories
forge test --match-path "test/unit/*" -vv
forge test --match-path "test/integration/*" -vv
forge test --match-path "test/fuzz/*" -vv
forge test --match-path "test/invariant/*" -vv
forge test --match-path "test/gas/*" --gas-report
```

### 4. Optional Live Mainnet Fork Sanity Check

`test/fork/MonkDonations.Fork.t.sol` safely skips when no RPC environment variable is set, and runs read-only state invariants when pointed at Base or Arbitrum One:

```bash
MONK_FORK_RPC_URL="https://mainnet.base.org" \
MONK_LIVE_ADDRESS="0xeB1ed6A08f0b5B2D0F8c9Bf59a709724Afb722E6" \
forge test --match-path "test/fork/*" -vv
```

---

## Multilingual Documentation & Official Channels

CyberTemple publishes full static verification guides in **8 languages** (`English`, `한국어`, `日本語`, `繁體中文`, `简体中文`, `Español`, `Português (Brasil)`, `Русский`):

- **English:** [cybertemple.io](https://cybertemple.io/) · [Verify a Draw](https://cybertemple.io/how-it-works/) · [Transparency](https://cybertemple.io/transparency/) · [Contracts](https://cybertemple.io/contracts/) · [Tarot Oracle](https://cybertemple.io/oracle/) · [FAQ](https://cybertemple.io/faq/)
- **한국어:** [cybertemple.io/ko/](https://cybertemple.io/ko/)
- **日本語:** [cybertemple.io/ja/](https://cybertemple.io/ja/)
- **繁體中文:** [cybertemple.io/zh-tw/](https://cybertemple.io/zh-tw/)
- **简体中文:** [cybertemple.io/zh-cn/](https://cybertemple.io/zh-cn/)
- **Español:** [cybertemple.io/es/](https://cybertemple.io/es/)
- **Português (Brasil):** [cybertemple.io/pt-br/](https://cybertemple.io/pt-br/)
- **Русский:** [cybertemple.io/ru/](https://cybertemple.io/ru/)

**Official Socials & Verification Repositories:**
- **GitHub:** [https://github.com/cybertemple-io/cybertemple-protocol](https://github.com/cybertemple-io/cybertemple-protocol)
- **X (Twitter):** [https://x.com/cybertemple_io](https://x.com/cybertemple_io)
- **Telegram:** [https://t.me/+mZ1fMeVuUi4xNWI9](https://t.me/+mZ1fMeVuUi4xNWI9)

---

## 中文协议概览（Chinese Summary）

**CyberTemple（赛博寺庙）** 是基于 **Ethereum L1 + Base L2 + Arbitrum One L2** 的可验证公平跨链抽奖与赛博禅宗链上协议：

- **L1 确权层（[`cybertemple.sol`](./cybertemple.sol)）**：总量固定 10,000 枚 Monk ERC-721 NFT，合约层强制执行“单钱包限持 1 枚”规则，并支持持有者将祈福铭文（`writeSlogan`）永久刻入以太坊主网。
- **跨链所有权镜像（[`OwnerMirrorSyncModule.sol`](./contracts/OwnerMirrorSyncModule.sol)）**：通过 **LayerZero V2** 将 L1 最新持有者状态同步至 Base 与 Arbitrum 的 `tokenOwnerMirror`，二级市场流转未同步前不会阻塞历史轮次已快照受益人的正常领奖。
- **L2 公平开奖与无 Bot 容错（[`CyberTempleDonations.sol`](./CyberTempleDonations.sol)）**：每轮由 **Chainlink VRF v2.5** 提供链上可验证随机数，90% 归入链上奖池分配、10% 用于协议运营；当 VRF 请求超时未回调时，任何公共地址均可触发链上超时恢复流程，无需依赖中心化后台机器人。
- **完整中文文档**：[简体中文官网](https://cybertemple.io/zh-cn/) · [机制与验奖指南](https://cybertemple.io/zh-cn/how-it-works/) · [透明度说明](https://cybertemple.io/zh-cn/transparency/) · [合约地址表](https://cybertemple.io/zh-cn/contracts/) · [78 张赛博禅宗塔罗图鉴](https://cybertemple.io/zh-cn/oracle/) · [常见问题](https://cybertemple.io/zh-cn/faq/)
