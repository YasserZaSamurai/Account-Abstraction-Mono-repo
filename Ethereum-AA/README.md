# ZaAccountAbstraction (Ethereum ERC-4337)

An enterprise-grade, highly secure Smart Contract Wallet fully compliant with the **ERC-4337 Account Abstraction** standard on Ethereum. This wallet combines multi-signature guardrails, daily budget constraints, time-locked administrative configurations, and an offline recovery mechanism to provide maximum defense-in-depth against key compromise.

---

## 🚀 Core Features

### 1. ERC-4337 EntryPoint Integration
* Fully compliant with the standard `IEntryPoint` architecture.
* Implements `validateUserOp` to seamlessly process incoming `PackedUserOperation` structs sent by alternative mempool Bundlers.
* Supports gas pre-funding logic via an automated internal toll-booth mechanic (`_payPrefund`).

### 2. Multi-Signature Authorization
* Operates as a dual-signature multi-sig requiring verification from both the **Owner** and a designated **Guardian** for standard administrative or high-value transactions.
* Leverages standard, flexible `abi.encode` packing to easily support single-signature operations when allowed, minimizing fallback decoding risks.

### 3. Defensive Daily Spending Limits
* **Fund Drain Prevention:** Implements a strict daily spending limit (e.g., 1 ETH) to prevent an attacker from wiping out the wallet's entire balance in a single execution loop.
* **Midnight Snap-to-Grid Reset:** Uses optimized integer math to calculate midnight UTC block timestamps, resetting the daily budget automatically on the first transaction of a new calendar day.

### 4. 24-Hour Time-Locked Upgrades
* Any request to modify or increase the daily spending limit undergoes a mandatory **24-hour cooling-off period**.
* The owner must call `requestLimitUpdate()`, wait out the time-lock window, and then invoke `finalizeLimitUpdate()` to clear the update state. This prevents an attacker with compromised hot keys from raising limits instantly.

### 5. Offline Emergency Recovery Key
* Features a privileged backdoor address (`s_recoveryKey`) intended to be kept completely offline (e.g., in cold storage or a hardware device).
* In the event of an active exploit or lost keys, the recovery key can instantly bypass standard validation and execute `emergencyRecovery()` to wipe out the compromised owner/guardian and assign fresh, safe keys.

---

## 🛠️ System Architecture Flow

1. **Off-Chain Packing:** The `SendPackedUserOp.s.sol` engine assembles transaction inputs into a `PackedUserOperation`.
2. **Cryptographic Signing:** The payload is hashed against the targeted `EntryPoint` address and Chain ID, generating an EIP-191 compliant digest signed by the owner (and optional guardian).
3. **EntryPoint Routing:** The EntryPoint contract calls `validateUserOp` on this wallet.
4. **Validation Guard:** The wallet verifies signatures, manages gas pre-funding via `_payPrefund`, tracks daily limits, and authorizes execution.

---

## 🧪 Testing Suite Highlight

The accompanying Foundry test suite verifies:
* **Happy Path:** Valid single/dual-signature executions under the limit.
* **Limit Enforcement:** Immediate reverts if cumulative daily spending crosses the threshold.
* **Time Travel Math:** Using `vm.warp` to explicitly test that daily limits reset accurately after 24 hours, and that time-locked configuration updates cannot be finalized prematurely.