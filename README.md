# EcoDerivative

A Clarity smart contract deployed on the Stacks blockchain that mints tokenized carbon footprint derivatives from product data, building a verifiable and composable environmental ledger on-chain.

Each derivative token series represents a measurable quantity of CO2-equivalent emissions tied to a real-world product. Approved oracles attest to product data accuracy, after which product owners may issue derivative token series. Token holders can transfer or permanently retire tokens, recording immutable carbon offset events on-chain.

---

## Features

- **Product Registry** — Register products with carbon intensity data (micro-grams CO2-equivalent per functional unit, scaled by 1,000,000 for integer precision).
- **Oracle Attestation** — Contract owner manages a set of approved oracles that verify product carbon data before derivatives can be issued.
- **Derivative Issuance** — Verified product owners mint token series backed by their product's CO2 intensity. Each token represents a fixed quantity of ug CO2e.
- **Token Transfers** — Transferable derivative tokens support direct transfers and delegated transfers via an allowance model.
- **Carbon Retirement** — Token holders permanently burn tokens to record on-chain carbon offsets. Each retirement event is immutably logged with a beneficiary and retirement hash.
- **Global and Per-Holder Ledgers** — Cumulative CO2 retirement tracked per holder and globally across all series.
- **Two-Step Ownership Transfer** — Contract governance uses a propose-and-accept pattern to safely hand off owner privileges.
- **Expiry Support** — Derivative series can be issued with an optional block-height expiry after which transfers and retirements are rejected.

---

## Contract Functions

### Oracle Management

| Function | Parameters | Description |
|---|---|---|
| `add-oracle` | `oracle: principal`, `name: string-ascii 64` | Registers a new approved oracle. Contract owner only. |
| `deactivate-oracle` | `oracle: principal` | Deactivates an existing oracle, revoking its ability to verify products. Contract owner only. |
| `reactivate-oracle` | `oracle: principal` | Restores an oracle to active status. Contract owner only. |

---

### Product Registry

| Function | Parameters | Description |
|---|---|---|
| `register-product` | `name: string-ascii 128`, `description: string-ascii 256`, `category: string-ascii 64`, `co2-intensity: uint`, `unit-label: string-ascii 32`, `metadata-hash: buff 32` | Registers a new product with its carbon footprint data. Returns the assigned `product-id`. Open to any principal. |
| `verify-product` | `product-id: uint` | An approved oracle attests to the accuracy of a product's carbon data, advancing its status to `VERIFIED`. |
| `update-product-co2` | `product-id: uint`, `co2-intensity: uint`, `metadata-hash: buff 32` | Product owner updates CO2 intensity before oracle verification. Only allowed while status is `PENDING`. |

---

### Derivative Issuance

| Function | Parameters | Description |
|---|---|---|
| `issue-derivative` | `product-id: uint`, `series-name: string-ascii 128`, `total-supply: uint`, `transferable: bool`, `expires-at: uint`, `series-hash: buff 32` | Issues a new derivative token series backed by a verified product. Full supply is credited to the issuer. Returns the assigned `derivative-id`. Pass `expires-at: u0` for no expiry. |
| `cancel-derivative` | `derivative-id: uint` | Issuer cancels an active derivative series, freezing all further transfers. |

---

### Token Transfers

| Function | Parameters | Description |
|---|---|---|
| `transfer` | `derivative-id: uint`, `amount: uint`, `recipient: principal` | Transfers tokens from the caller to a recipient. The series must be transferable, active, and not expired. |
| `approve` | `derivative-id: uint`, `spender: principal`, `amount: uint` | Grants a spender an allowance to transfer tokens on the caller's behalf. |
| `transfer-from` | `derivative-id: uint`, `amount: uint`, `owner: principal`, `recipient: principal` | Transfers tokens from `owner` to `recipient` using the caller's allowance. Consumes the allowance. |

---

### Carbon Retirement

| Function | Parameters | Description |
|---|---|---|
| `retire` | `derivative-id: uint`, `amount: uint`, `beneficiary: string-ascii 128`, `retirement-hash: buff 32` | Permanently burns tokens and records an immutable retirement event. Returns the total ug CO2e retired in the transaction. Updates both the per-holder and global CO2 ledgers. |

---

### Ownership Governance

| Function | Parameters | Description |
|---|---|---|
| `propose-owner` | `new-owner: principal` | Contract owner nominates a new owner. Does not transfer ownership immediately. |
| `accept-ownership` | — | The nominated principal calls this to finalize the ownership handoff. |

---

### Read-Only Queries

| Function | Parameters | Returns |
|---|---|---|
| `get-product` | `product-id: uint` | Full product record or `none`. |
| `get-derivative` | `derivative-id: uint` | Full derivative record or `none`. |
| `get-balance` | `derivative-id: uint`, `holder: principal` | Token balance for the holder in the given series. |
| `get-allowance` | `derivative-id: uint`, `owner: principal`, `spender: principal` | Current allowance granted by `owner` to `spender`. |
| `get-retirement` | `derivative-id: uint`, `holder: principal`, `retired-at: uint` | Retirement record for a specific event. |
| `get-holder-co2-retired` | `holder: principal` | Cumulative ug CO2e retired by the holder across all series. |
| `get-global-co2-retired` | — | Lifetime ug CO2e retired across the entire contract. |
| `get-total-derivatives-minted` | — | Total number of derivative series ever issued. |
| `get-oracle-info` | `oracle: principal` | Oracle record or `none`. |
| `get-next-product-id` | — | Next product ID to be assigned. |
| `get-next-derivative-id` | — | Next derivative ID to be assigned. |
| `get-owner-product-count` | `owner: principal` | Number of products registered by the owner. |
| `calc-co2-for-amount` | `derivative-id: uint`, `amount: uint` | Calculates total ug CO2e represented by `amount` tokens of a given series. |
| `is-derivative-active` | `derivative-id: uint` | Returns `true` if the series is active and not expired. |
| `get-series-info` | `derivative-id: uint` | Summary of derivative series metadata or `none`. |

---

## Error Codes

| Constant | Code | Meaning |
|---|---|---|
| `ERR-NOT-OWNER` | u100 | Caller is not the contract owner. |
| `ERR-NOT-AUTHORIZED` | u101 | Caller lacks permission for this action. |
| `ERR-PRODUCT-NOT-FOUND` | u102 | No product exists with the given ID. |
| `ERR-DERIVATIVE-NOT-FOUND` | u103 | No derivative series exists with the given ID. |
| `ERR-ALREADY-EXISTS` | u104 | Resource already exists. |
| `ERR-INVALID-AMOUNT` | u105 | Amount must be greater than zero. |
| `ERR-INVALID-PARAMS` | u106 | One or more parameters are invalid. |
| `ERR-INSUFFICIENT-BALANCE` | u107 | Holder balance or allowance is too low. |
| `ERR-NOT-TRANSFERABLE` | u108 | The derivative series is not transferable. |
| `ERR-ORACLE-NOT-FOUND` | u109 | No oracle registered at the given principal. |
| `ERR-ALREADY-RETIRED` | u110 | Tokens have already been retired. |
| `ERR-NOT-VERIFIED` | u111 | Product has not been verified by an oracle. |
| `ERR-EXPIRED` | u112 | The derivative series has passed its expiry block. |

---

## Derivative Status Codes

| Constant | Value | Meaning |
|---|---|---|
| `STATUS-PENDING` | u0 | Product registered, awaiting oracle verification. |
| `STATUS-VERIFIED` | u1 | Product attested by an approved oracle. |
| `STATUS-ACTIVE` | u2 | Derivative series is live and operational. |
| `STATUS-RETIRED` | u3 | Reserved for fully retired series. |
| `STATUS-CANCELLED` | u4 | Derivative series cancelled by issuer. |

---

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) v2.x or later
- [Node.js](https://nodejs.org/) v18 or later (for integration tests)
- [Git](https://git-scm.com/)

### Install Clarinet

```bash
# macOS via Homebrew
brew install clarinet

# Or via cargo
cargo install clarinet
```

### Clone and Initialize

```bash
git clone https://github.com/your-org/eco-derivative.git
cd eco-derivative
```

### Project Structure

```
eco-derivative/
├── contracts/
│   └── eco-derivative.clar
├── tests/
│   └── eco-derivative.test.ts
├── settings/
│   ├── Devnet.toml
│   └── Mainnet.toml
└── Clarinet.toml
```

Add the contract to `Clarinet.toml`:

```toml
[contracts.eco-derivative]
path = "contracts/eco-derivative.clar"
clarity_version = 3
epoch = "3.0"
```

### Check and Test

```bash
# Syntax check
clarinet check

# Run tests in the simulated chain
clarinet test

# Launch interactive console
clarinet console
```

---

## Deployment

### Local Devnet

```bash
clarinet devnet start
```

This spins up a local Stacks node, Bitcoin node, and API server. The contract is deployed automatically using the accounts defined in `settings/Devnet.toml`.

### Testnet

1. Ensure your deployer wallet is funded with testnet STX from the [Stacks faucet](https://explorer.hiro.so/sandbox/faucet?chain=testnet).

2. Deploy using the Clarinet CLI:

```bash
clarinet deployments apply --devnet   # devnet
clarinet deployments apply --testnet  # testnet
```

Or use `stacks.js` / the Hiro Platform for a guided deployment.

3. Confirm deployment on the [Stacks Explorer](https://explorer.hiro.so/?chain=testnet).

### Mainnet

1. Fund the deployer address with sufficient STX to cover transaction fees.

2. Generate and review the deployment plan:

```bash
clarinet deployments generate --mainnet
```

3. Apply the deployment:

```bash
clarinet deployments apply --mainnet
```

4. Verify the deployed contract on the [Stacks Explorer](https://explorer.hiro.so/).

---

## Usage Example

The following sequence illustrates the full lifecycle using Clarinet console or `stacks.js`.

**1. Add an oracle (contract owner)**
```clarity
(contract-call? .eco-derivative add-oracle 'ST1ORACLE... "CarbonTrust")
```

**2. Register a product**
```clarity
(contract-call? .eco-derivative register-product
  "Organic Cotton T-Shirt"
  "100% organic cotton, fair trade certified"
  "Apparel"
  u5500000          ;; 5.5 kg CO2e per unit (scaled by 1,000,000)
  "unit"
  0x<sha256-of-offchain-data>
)
```

**3. Oracle verifies the product**
```clarity
(contract-call? .eco-derivative verify-product u1)
```

**4. Product owner issues a derivative series**
```clarity
(contract-call? .eco-derivative issue-derivative
  u1                    ;; product-id
  "EcoCotton-2025-A"
  u10000                ;; total supply
  true                  ;; transferable
  u0                    ;; no expiry
  0x<series-hash>
)
```

**5. Transfer tokens**
```clarity
(contract-call? .eco-derivative transfer u1 u500 'ST1RECIPIENT...)
```

**6. Retire tokens to record a carbon offset**
```clarity
(contract-call? .eco-derivative retire
  u1
  u100
  "Acme Corp 2025 Sustainability Report"
  0x<retirement-evidence-hash>
)
```

---

## Carbon Accounting Notes

- `co2-intensity` and `co2-per-token` are stored in **micro-grams of CO2-equivalent (ug CO2e)**, scaled by `1,000,000`.
- To represent **1 kg CO2e**, store `u1000000000` (1,000,000 ug * 1,000 = 1 kg).
- All arithmetic uses unsigned integers; no floating-point conversions occur on-chain.
- The `metadata-hash` and `retirement-hash` fields hold SHA-256 digests of off-chain documents, enabling auditability without storing raw data on-chain.

---

## License

MIT