# Security Policy & Trust Boundaries

## 1. Anti-Phishing & User Safety

- **Official Domains Only:** CyberTemple's official web interfaces are hosted exclusively at [`https://cybertemple.io`](https://cybertemple.io/) and [`https://cybertemple.eth.limo`](https://cybertemple.eth.limo/).
- **Never Share Secrets:** CyberTemple contributors will never ask for your seed phrase, private key, or blind wallet signature over Telegram, X (Twitter), Discord, or GitHub.
- **Verify Every Address:** Before signing any transaction, compare all 42 characters of the target contract address against the [Official Contract Registry](https://cybertemple.io/contracts/):
  - Ethereum L1 (`Chain ID 1`): `0x10E4c5372c4ec298DfC62caF7d1c2826a7E0B6C3`
  - Base (`Chain ID 8453`): `0xeB1ed6A08f0b5B2D0F8c9Bf59a709724Afb722E6`
  - Arbitrum One (`Chain ID 42161`): `0xf27D50AeFa26c43A98Fa9bceAEDDD8DE4A30836e`

## 2. Onchain Security Properties & Scope

- **Randomness Integrity:** Winning Monk IDs on Base and Arbitrum One are derived exclusively from fulfilled **Chainlink VRF v2.5** random words. Neither the developer address, the governance Safe, nor any frontend can choose or alter a VRF random word.
- **Bot-Free Recovery:** Pending VRF timeout retries/aborts and expired claim sweeps follow explicit onchain timestamps and rules without requiring a privileged off-chain keeper bot.
- **Cross-Chain Mirror Boundary:** L2 NFT holder rewards settle against each L2 contract's `tokenOwnerMirror` state updated via LayerZero V2 from Ethereum L1. Always read the full [Transparency & Governance Model](https://cybertemple.io/transparency/) for administrative role boundaries and round snapshot mechanics.
- **Client-Side Tarot Readings:** Cyber-Zen Tarot readings (`/oracle/` and Daily Oracle spreads) are deterministic client-side reflections paired with round donations; they do not consume Chainlink VRF and do not alter round draw probabilities.

## 3. Responsible Vulnerability Disclosure

If you discover a potential smart contract or protocol security issue:

1. **Do NOT open a public GitHub issue or publish exploit proof-of-concept code publicly** before maintainers have assessed the report.
2. Contact the maintainers privately via direct message on our official X account ([`@cybertemple_io`](https://x.com/cybertemple_io)) or request a private maintainer contact through the official Telegram channel ([`https://t.me/+mZ1fMeVuUi4xNWI9`](https://t.me/+mZ1fMeVuUi4xNWI9)).
3. Provide the affected chain, contract address, function name, and a minimal Foundry reproduction test where possible.
