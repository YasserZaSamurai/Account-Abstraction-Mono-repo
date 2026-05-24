# ZaZksyncAccountAbstraction (zkSync Native AA)

A native Smart Contract Wallet optimized specifically for the unique architecture of **zkSync Era**. Unlike standard EVM networks, zkSync features native Account Abstraction at the kernel level, allowing this contract to interface directly with the network's system contracts without requiring an external EntryPoint intermediary.

---

## 🚀 Core Features

### 1. Native zkSync Architecture Integration
* Implements the `IAccount` interface required by zkSync Era.
* Handled exclusively by the system **Bootloader** formal address during transaction lifecycle validation phases.
* Custom-built to parse and process zkSync system `Transaction` structs and EIP-712 transaction types (`113`).

### 2. Multi-Signature Security
* Requires dual-cryptographic validation from both the primary **Owner** and a secondary **Guardian**.
* Signature validation parses signatures dynamically during the system bootloader's execution loop to safely ensure multi-party alignment.

### 3. Risk Mitigation: Daily Spending Limits
* Implements a custom defensive spending cap to act as a fire-break during unexpected account compromise.
* Tracks daily history using calendar day intervals to seamlessly adjust remaining allowances on a rolling basis.

### 4. Time-Locked Limit Customization
* Protects the core budget configuration from fast-acting exploits. 
* Changes to spending policies are protected by a strict **24-hour time-lock**, forcing an explicit waiting period between registering a configuration change and applying it to the system state.

### 5. Cold Storage Emergency Recovery
* Incorporates an immutable offline recovery module (`emergencyRecovery`).
* Controlled by a dedicated, isolated `s_recoveryKey` that overrides existing administrative storage variables to reset the account's operational structure during emergencies.

---

## 🛠️ zkSync Transaction Lifecycle Flow

Because zkSync handles AA natively, the execution order bypasses standard ERC-4337 mechanics:

1. **Bootloader Validation:** The network Bootloader calls `validateTransaction`. The account checks the signature validity and increments nonces.
2. **Paymaster Interaction:** The Bootloader routes to the designated Paymaster contract independently to handle gas fees.
3. **Execution Phase:** Upon a successful validation code receipt from the account, the Bootloader calls `executeTransaction` to run the underlying smart contract calldata.

---

## 🧪 Testing Suite Highlight

The Foundry-zkSync testing suite ensures:
* **Bootloader Isolation:** Explicit checks confirming that standard validation routines strictly reject calls unless originating from the `BOOTLOADER_FORMAL_ADDRESS`.
* **Paymaster Separation:** Integration mocks ensuring that paymaster validation rejections gracefully fail outside the account context without breaking state invariants.
* **Time-Warp Sanity:** Rigorous environment timestamp simulation verifying 24-hour spend limits reset correctly and time-locks cleanly deny premature finalization.