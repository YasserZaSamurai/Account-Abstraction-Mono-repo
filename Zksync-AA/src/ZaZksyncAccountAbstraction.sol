// SPDX-License-Identifier: MIT

pragma solidity 0.8.28;

import {console} from "forge-std/console.sol";
// OZ imports:
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {
    MessageHashUtils
} from "@openzeppelin/contracts/utils/cryptography/MessageHashUtils.sol";
import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";

// Zksync imports:
import {
    Transaction,
    MemoryTransactionHelper
} from "lib/foundry-era-contracts/src/system-contracts/contracts/libraries/MemoryTransactionHelper.sol";
import {
    NONCE_HOLDER_SYSTEM_CONTRACT,
    BOOTLOADER_FORMAL_ADDRESS,
    DEPLOYER_SYSTEM_CONTRACT
} from "lib/foundry-era-contracts/src/system-contracts/contracts/Constants.sol";
import {
    SystemContractsCaller
} from "lib/foundry-era-contracts/src/system-contracts/contracts/libraries/SystemContractsCaller.sol";
import {
    IAccount,
    ACCOUNT_VALIDATION_SUCCESS_MAGIC
} from "lib/foundry-era-contracts/src/system-contracts/contracts/interfaces/IAccount.sol";
import {
    INonceHolder
} from "lib/foundry-era-contracts/src/system-contracts/contracts/interfaces/INonceHolder.sol";
import {
    Utils
} from "lib/foundry-era-contracts/src/system-contracts/contracts/libraries/Utils.sol";

/**
 * Life cycle of a type 113 (0x71) trx (EIP-712)
 *
 * Phase 1 (Validation): (Done by API client node)
 * 1. The user sends the trx to zksync API client (Sort of a light node).
 * 2. Zksync client checks if the nonce is unique by querying the NonceHolder system contract (One of built in system contracts on zksync which handle a lot of functionalities they provide).
 * 3. The Zksync API client will call validateTransaction, which must update the nonce (Called by bootloader).
 * 4. The Zksync API client checks if the nonce is actually updated.
 * 5. The Zksync API client will call for payForTransaction, prepareForPaymaster & validateAndPayForPaymasterTransaction.
 * 6. The Zksync API client verifies that the bootloader gets paid.
 * For example the contract 0xalot of zeros 8006 is the deployer contract, lets break this down on ethereum to deploy a contract u send a trx containing the compiled code of smart contract without defining a recipient, unlike Eth on zksync u call a function on ContractDeployer contract which handles the deployment for u.
 * Nb.: This is why when u try to execute the commands working with eth on foundry they dont work for zksync.
 *
 * Phase 2 (Execution) : (Done by main node)
 * 7. The Zksync API client passes the validated trx to the main node / sequencer (Both r the same thing).
 * 8. The main node will call executeTransaction function.
 * 9. If paymaster is used the postTransaction is called.
 */

/**
@title ZaZksyncAccountAbstraction
@author Yasser Ibrahim (Za Samurai)
@notice This is an account abstraction contract using Zksync's built in Bootloader with the same specs of Ethereum's AA...
 */
contract ZaZksyncAccountAbstraction is IAccount, Ownable {
    using MemoryTransactionHelper for Transaction; // To use the functions inside MemoryTransactionHelper whenever we use the struct variable Transaction.
    /*//////////////////////////////////// Errors /////////////////////////////////////////////*/
    error ZaZksyncAccountAbstraction__NotFromBootloader();
    error ZaZksyncAccountAbstraction__NotFromBootloaderOrOwner();
    error ZaZksyncAccountAbstraction__FailedToPay();
    error ZaZksyncAccountAbstraction__InvalidSignature();
    error ZaZkysncAccountAbstraction__NotEnoughBalance();
    error ZaZksyncAccountAbstraction__ExecutionFailed();
    error ZaZksyncAccountAbstraction__ExceedsDailyLimit();
    error ZaZksyncAccountAbstraction__NoUpdatePending();
    error ZaZksyncAccountAbstraction__TimeLockNotReady();
    error ZaZksyncAccountAbstraction__InvalidGuardianOrRecoverKeyAddress();
    error ZaZksyncAccountAbstraction__NotFromRecoveryKey();

    /*//////////////////////////////////// Events /////////////////////////////////////////////*/
    event LimitUpdateRequested(uint256 newLimit, uint256 effectiveTime);
    event LimitUpdated(uint256 newLimit);
    event AccountRecovered(address newOwner, address newGuardian);
    /*////////////////////////////////////// State Variables //////////////////////////////////////*/
    // Daily spending limit variavles:
    uint256 private s_dailyLimit;
    uint256 private s_amountSpentToday;
    uint256 private s_lastResetTime;
    uint256 private constant SECONDS_IN_A_DAY = 86400;
    // Timelock variables:
    uint256 private s_pendingLimit;
    uint256 private s_limitUpdateTimestamp;
    uint256 private constant UPDATE_DELAY = 24 hours;
    // Guardian variable for Multi-sig:
    address private s_guardian;
    // Recovery backdoor variable:
    address private s_recoveryKey;

    /*//////////////////////////////////// Modifiers ///////////////////////////////////////////*/
    modifier requireFromBootloader() {
        if (msg.sender != BOOTLOADER_FORMAL_ADDRESS) {
            revert ZaZksyncAccountAbstraction__NotFromBootloader();
        }
        _;
    }

    modifier requireFromBootloaderOrOwner() {
        if (msg.sender != BOOTLOADER_FORMAL_ADDRESS && msg.sender != owner()) {
            revert ZaZksyncAccountAbstraction__NotFromBootloaderOrOwner();
        }
        _;
    }

    /*////////////////////////////////////// Constructor //////////////////////////////////////*/
    constructor(
        uint256 dailyLimit,
        address guardian,
        address recoveryKey
    ) Ownable(msg.sender) {
        if (guardian == address(0)) {
            revert ZaZksyncAccountAbstraction__InvalidGuardianOrRecoverKeyAddress();
        }
        s_dailyLimit = dailyLimit;
        s_lastResetTime =
            (block.timestamp / SECONDS_IN_A_DAY) *
            SECONDS_IN_A_DAY; // Did this to sync with the midnight UTC reset timer
        s_guardian = guardian;
        s_recoveryKey = recoveryKey;
    }

    receive() external payable {}

    /*//////////////////////////////////// External Functions ///////////////////////////////////////////*/
    /**
    @notice This function is called by the bootloader during the validation phase of the transaction. It receives the transaction data and validates it according to the logic defined in the _validateTransaction function. It returns a magic value that indicates whether the validation was successful or not.
    @notice _txHash The hash of transaction data.
    @notice _suggestedSignedHash The hash suggested by the Bootloader, it does that to save some gas as in case u gonna use this u wont need to calculate the hash in ur contract.
    Nb.: as comfy & cheap as it is to use the suggested hash but it isn't as safe as u calculating the hash inside ur contract.
    @param _transaction The transaction data needed for validation.
    @notice must increase the nonce
    @notice must validate the trx (check if the owner signed the trx)
    @notice as we r not going to use a pay master we will also check if there is enough balance in this account to complete the trx
     */
    function validateTransaction(
        // These are commented because the one who will call this function is the Zksync's boot loader which allows u to do some crazy customizations.
        bytes32 /*_txHash*/,
        bytes32 _suggestedSignedHash,
        Transaction memory _transaction
    ) external payable requireFromBootloader returns (bytes4 magic) {
        return _validateTransaction(_suggestedSignedHash, _transaction);
    }

    function executeTransaction(
        bytes32 /*_txHash*/,
        bytes32 _suggestedSignedHash,
        Transaction memory _transaction
    ) external payable requireFromBootloaderOrOwner {
        _executeTransaction(_suggestedSignedHash, _transaction);
    }

    // There is no point in providing possible signed hash in the `executeTransactionFromOutside` method,
    // since it typically should not be trusted.
    // This is like u sign a trx --> send the trx to ur friend --> then ur friend can execute the trx for u
    // Nb. This trx needs to be validated before executing
    // This lets an external actor:
    // Take your signed transaction
    // Submit & execute it for you
    // Useful for:
    // Relayers
    // Session keys
    // Meta-transactions
    // It manually calls:
    // ✔ _validateTransaction
    // ✔ _executeTransaction
    // instead of relying on bootloader to do the validation.
    // Nb.: Commented this as firstly it isn't something we should be using and secondly it kept giving an error because of hash mismatch
    // function executeTransactionFromOutside(
    //     bytes32 _suggestedSignedHash,
    //     Transaction memory _transaction
    // ) external payable {
    //     bytes4 magic = _validateTransaction(_suggestedSignedHash, _transaction);
    //     if (magic != ACCOUNT_VALIDATION_SUCCESS_MAGIC) {
    //         revert ZaZksyncAccountAbstraction__InvalidSignature();
    //     }
    //     _executeTransaction(_suggestedSignedHash, _transaction);
    // }
    /**
    
    @notice This function pays for the trasnaction
    @param _transaction The transaction data needed for validation.
     */
    function payForTransaction(
        bytes32 /*_txHash*/,
        bytes32 /*_suggestedSignedHash*/,
        Transaction memory _transaction
    ) external payable {
        bool success = _transaction.payToTheBootloader(); // From MemoryTransactionHelper functions
        if (!success) {
            revert ZaZksyncAccountAbstraction__FailedToPay();
        }
    }
    // This function is empty cause first we didnt set a paymaster, second it is required as we r inheriting from the interface IAccount.
    function prepareForPaymaster(
        bytes32 _txHash,
        bytes32 possibleSignedHash,
        Transaction memory _transaction
    ) external payable {}

    /**
    @notice This function is like the remote control it starts the 24 hours window before actually changing the limit
    @param _newLimit The new limit set by the owner.
     */
    function requestLimitUpdate(uint256 _newLimit) external onlyOwner {
        s_pendingLimit = _newLimit;
        s_limitUpdateTimestamp = block.timestamp + UPDATE_DELAY;
        emit LimitUpdateRequested(_newLimit, s_limitUpdateTimestamp);
    }

    /**
    @notice This function actually executes the update after the 24 hours have passed
     */
    function finalizeLimitUpdate() external {
        if (s_limitUpdateTimestamp == 0) {
            revert ZaZksyncAccountAbstraction__NoUpdatePending();
        }

        if (block.timestamp < s_limitUpdateTimestamp) {
            revert ZaZksyncAccountAbstraction__TimeLockNotReady();
        }

        s_dailyLimit = s_pendingLimit;
        s_limitUpdateTimestamp = 0;
        emit LimitUpdated(s_dailyLimit);
    }

    function emergencyRecovery(address newOwner, address newGuardian) external {
        // 1. Strict the access to the recoveryKey:
        if (msg.sender != s_recoveryKey) {
            revert ZaZksyncAccountAbstraction__NotFromRecoveryKey();
        }
        // 2. Prevent burning the wallet:
        if (newOwner == address(0) || newGuardian == address(0)) {
            revert ZaZksyncAccountAbstraction__InvalidGuardianOrRecoverKeyAddress();
        }
        // 3. Transfering the ownership to the new owner... will use Openzeppelin's _transferOwnership function:
        _transferOwnership(newOwner);
        s_guardian = newGuardian;
        emit AccountRecovered(newOwner, newGuardian);
    }
    /*//////////////////////////////////// Internal Functions ///////////////////////////////////////////*/
    /**
    @notice This function validates the transaction by firstly calling the NonceHolder contract and incrementing the nonce .
    @notice Then it checks for the balance if there is enough Eth to pay for gas. 
    @notice It then checks the signature and recovers it finally comparing it to the owner's & the guardian's signatures to give the approval
    @param _transaction The transaction data needed for validation.
     */
    function _validateTransaction(
        bytes32 _suggestedSignedHash,
        Transaction memory _transaction
    ) internal returns (bytes4 magic) {
        // 1. Call NonceHolder and increment nonce:
        // Nb.: This should be commented out while testing in the foundry environment (Anvil).
        // Nb.: Whenever an AA transaction happens on zksync NonceHolder contract is called, this contract sets in a specific address(0x8003)... but to anvil this address isn't a contract it is just an empty address this is why we comment out this part while locally testing
        //***Nb.: This is CRUCIAL U have to un-comment this part when deploying to the mainnet or zksync's testnet ***/
        // SystemContractsCaller.systemCallWithPropagatedRevert(
        //     uint32(gasleft()),
        //     address(NONCE_HOLDER_SYSTEM_CONTRACT),
        //     0,
        //     abi.encodeCall(
        //         INonceHolder.incrementMinNonceIfEquals,
        //         (_transaction.nonce)
        //     )
        // );
        // 1. Check for fees to pay:
        uint256 totalRequiredBalance = _transaction.totalRequiredBalance(); // From MemoryTransactionHelper library
        if (totalRequiredBalance > address(this).balance) {
            revert ZaZkysncAccountAbstraction__NotEnoughBalance();
        }

        // 2. Get raw hash (NO MessageHashUtils prefix!):
        bytes32 trxHash = _suggestedSignedHash;
        // If the bootloader fails to generate the hash... only then pay the gas and generate it manually.
        if (trxHash == bytes32(0)) {
            trxHash = _transaction.encodeHash();
        }

        // 3. Split signatures:
        (bytes memory ownerSig, bytes memory guardianSig) = _splitSignatures(
            _transaction.signature
        );

        // 4. Recover the signatures directly against the raw hash:
        address recoveredOwner = ECDSA.recover(trxHash, ownerSig);
        address recoveredGuardian = ECDSA.recover(trxHash, guardianSig);

        console.log("--- DEBUG HASHES ---");
        console.logBytes32(trxHash);
        console.log("Expected Owner:  ", owner());
        console.log("Recovered Owner: ", recoveredOwner);
        console.log("Expected Guardian: ", s_guardian);
        console.log("Recovered Guardian:", recoveredGuardian);

        // 5. Verify:
        bool isValid = (recoveredOwner == owner() &&
            recoveredOwner != address(0) &&
            recoveredGuardian == s_guardian &&
            recoveredGuardian != address(0));

        if (isValid) {
            magic = ACCOUNT_VALIDATION_SUCCESS_MAGIC;
        } else {
            magic = bytes4(0);
        }
        return magic;
    }
    // Nb.: The manual way of hashing the transaction... it gave an error while testing with mismatched transaction hashes, again this is because of the difference in hashing between anvil and zksync's environment u can use this version if u will deploy on zksync itself
    // function _validateTransaction(
    //     Transaction memory _transaction
    // ) internal returns (bytes4 magic) {
    //     // 1. Call NonceHolder and increment nonce:
    //     // Nb.: This should be commented out while testing in the foundry environment (Anvil).
    //     // SystemContractsCaller.systemCallWithPropagatedRevert(
    //     //     uint32(gasleft()),
    //     //     address(NONCE_HOLDER_SYSTEM_CONTRACT),
    //     //     0,
    //     //     abi.encodeCall(
    //     //         INonceHolder.incrementMinNonceIfEquals,
    //     //         (_transaction.nonce)
    //     //     )
    //     // );
    //     // 2. Check for fees to pay:
    //     uint256 totalRequiredBalance = _transaction.totalRequiredBalance(); // From MemoryTransactionHelper library
    //     if (totalRequiredBalance > address(this).balance) {
    //         revert ZaZkysncAccountAbstraction__NotEnoughBalance();
    //     }
    //     // 3. Check for signature:
    //     bytes32 trxHash = _transaction.encodeHash(); // From MemoryTransactionHelper library
    //     bytes32 convertedHash = MessageHashUtils.toEthSignedMessageHash(
    //         trxHash
    //     );
    //     // 4. Split signatures:
    //     (bytes memory ownerSig, bytes memory guardianSig) = _splitSignatures(
    //         _transaction.signature
    //     );
    //     // 5. Recover the signatures:
    //     address recoveredOwner = ECDSA.recover(convertedHash, ownerSig);
    //     address recoveredGuardian = ECDSA.recover(convertedHash, guardianSig);

    //     console.log("Expected Owner:  ", owner());
    //     console.log("Recovered Owner: ", recoveredOwner);
    //     console.log("Expected Guardian: ", s_guardian);
    //     console.log("Recovered Guardian:", recoveredGuardian);
    //     // 6. Verify:
    //     bool isValid = (recoveredOwner == owner() &&
    //         recoveredOwner != address(0) &&
    //         recoveredGuardian == s_guardian &&
    //         recoveredGuardian != address(0));
    //     if (isValid) {
    //         magic = ACCOUNT_VALIDATION_SUCCESS_MAGIC; // Equal to boolean true
    //     } else {
    //         magic = bytes4(0); // Equal to false
    //     }
    //     return magic;
    // }

    /**
    @notice This function executes the transaction after the validation is done.
    @param _transaction The transaction data needed for execution.
    @param _suggestedSignedHash The hash suggested by the bootloader
     */
    function _executeTransaction(
        bytes32 _suggestedSignedHash,
        Transaction memory _transaction
    ) internal {
        address to = address(uint160(_transaction.to)); // Type casting address to uint256 but this can't be done without converting to uint160
        // Nb.: Storing to as a uint256 makes low-level memory operations and hashing more efficient for the Bootloader.
        uint128 value = Utils.safeCastToU128(_transaction.value);
        bytes memory data = _transaction.data;

        if (msg.sender == BOOTLOADER_FORMAL_ADDRESS) {
            // include gas in the limit check:
            uint256 totalCost = _transaction.totalRequiredBalance(); // From MemoryTransactionHelper contract
            _updateAndCheckSpendingLimit(totalCost);
        }
        // If to is the deployer and u r trying to deploy a new smart contract we need to use zksync's DEPLOYER_SYSTEM_CONTRACT deployer, if u r trying to do or deploy anything else (such as sending money or interacting with dApps) move to the else block...
        // Nb.: This is for security purposes as zksync can not use the CREATE opcode like the standard EVM, it hashes the bytecode and saves it while the actual code is passed in a seperate transaction field called factory_deps
        // Nb.: As this is fairly complex zksync offloads the deployment process to ContractDeployer contract, unlike ethereum that whenever u need to deploy a contract u leave the to field blank in zksync it is different as u need to call the ContractDeployer in order to deploy.
        // Nb.: About the security part above zksync created the System contracts to live restrictly in Kernel space this dont allow any contract to interact with them through assembly or standard solidity call() function
        // Nb.: For a contract to interact with the system contracts the transaction has to carry a special cryptographic passport call isSystem flag, This is exactly what the SystemContractsCaller library does.

        if (to == address(DEPLOYER_SYSTEM_CONTRACT)) {
            uint32 gas = Utils.safeCastToU32(gasleft());
            SystemContractsCaller.systemCallWithPropagatedRevert(
                gas,
                to,
                value,
                data
            );
        } else {
            // Nb.: Used assembly for gas efficency and to have complete control of over memory...
            bool success;
            assembly {
                // This acts like a normal wallet executing a transaction:
                success := call( // call is an opcode that performs an external call to another address.
                    gas(), // Call receives all remaining gas.
                    to, // Who u r calling.
                    value, // Amount in wei sent to the call.
                    add(data, 0x20), // data points to the length while add(data, 0x20) points to the start of the actual data bytes.
                    mload(data), // loads the first 32 bytes stored at data and this is the length of the bytes array.
                    0, // You don't store any returned data.
                    0 // You don't expect any returned data
                )
            }
            if (!success) {
                revert ZaZksyncAccountAbstraction__ExecutionFailed();
            }
        }
    }

    /**
     * @notice Resets the daily spending counter if midnight UTC has passed and checks if the current
     * transaction exceeds the remaining daily limit.
     * @dev This function uses a fixed-window reset (Midnight UTC) to ensure predictable user experience.
     * @param value The total cost (Value + Gas for zkSync) of the current transaction.
     */
    function _updateAndCheckSpendingLimit(uint256 value) internal {
        // Check if 24 hours passed:
        uint256 currentDayTimestamp = (block.timestamp / SECONDS_IN_A_DAY) *
            SECONDS_IN_A_DAY;

        if (currentDayTimestamp > s_lastResetTime) {
            s_amountSpentToday = 0;
            s_lastResetTime = currentDayTimestamp;
        }

        if (s_amountSpentToday + value > s_dailyLimit) {
            revert ZaZksyncAccountAbstraction__ExceedsDailyLimit();
        }
        s_amountSpentToday += value;
    }

    /**
     * @dev Splits a 130-byte concatenated signature into two 65-byte signatures.
     * @param signatures The concatenated 130 bytes (Owner Sig + Guardian Sig).
     * @return ownerSig The first 65 bytes.
     * @return guardianSig The second 65 bytes.
     * @notice This function can use either memory or calldata
     * @notice Using memory will use more gas but it is more flexible to use and more interactive plus being more secure to not over write any data
     * @notice while using calldata is cheaper and practical if u will not grab any data from memory
     * @notice I wrote the function in both methods but ill be using the memory method here as _transaction variable is stored in memory
     */

    function _splitSignatures(
        bytes memory signatures
    ) internal pure returns (bytes memory ownerSig, bytes memory guardianSig) {
        // Ensure the length of the signature is 130 bytes:
        require(signatures.length == 130, "Invalid signature length");
        // 130 bytes for the dual sig:
        ownerSig = new bytes(65);
        guardianSig = new bytes(65);

        assembly {
            // signatures is the pointer to memory location
            // skipping the 32 bytes which represent the length:
            let dataStart := add(signatures, 0x20) // 0x20 = 32 bytes

            // 1. Copy the first 65 bytes to ownerSig
            // Skipping the length in order to write directly to it's data:
            let ownerData := add(ownerSig, 0x20)
            mstore(ownerData, mload(dataStart)) // bytes 0-31
            mstore(add(ownerData, 0x20), mload(add(dataStart, 0x20))) // bytes 32-63
            mstore8(add(ownerData, 0x40), byte(0, mload(add(dataStart, 0x40)))) // byte 64

            // 2. Copy the second 65 bytes to guardianSig
            // Skipping the length in order to write directly to it's data:
            let guardianData := add(guardianSig, 0x20)
            let secondSigStart := add(dataStart, 65)
            mstore(guardianData, mload(secondSigStart)) // bytes 65-96
            mstore(add(guardianData, 0x20), mload(add(secondSigStart, 0x20))) // bytes 97-128
            mstore8(
                add(guardianData, 0x40),
                byte(0, mload(add(secondSigStart, 0x40)))
            ) // byte 129
        }
    }

    // Nb.: The for loop method is way more expensive comparing to assembly this is why i used the assembly method.
    // function _splitSignatures(
    //     bytes memory signatures
    // ) internal pure returns (bytes memory ownerSig, bytes memory guardianSig) {
    //     require(signatures.length == 130, "Invalid signature length");

    //     ownerSig = new bytes(65);
    //     guardianSig = new bytes(65);

    //     for (uint256 i = 0; i < 65; i++) {
    //         ownerSig[i] = signatures[i];
    //         guardianSig[i] = signatures[i + 65];
    //     }
    // }

    // The calldata version:
    // function _splitSignatures(
    //     bytes calldata signatures
    // ) internal pure returns (bytes memory ownerSig, bytes memory guardianSig) {
    //     require(signatures.length == 130, "Invalid signature length");
    //     ownerSig = new bytes(65);
    //     guardianSig = new bytes(65);

    //     assembly {
    //         let dataStart := signatures.offset
    //         calldatacopy(add(ownerSig, 0x20), dataStart, 65)
    //         calldatacopy(add(guardianSig, 0x20), add(dataStart, 65), 65)
    //     }
    // }
    /*///////////////////////////////////// Getters //////////////////////////////////////////////*/

    function getDailyLimit() external view returns (uint256) {
        return s_dailyLimit;
    }

    function getAmountSpentToday() external view returns (uint256) {
        return s_amountSpentToday;
    }

    function getPendingLimit() external view returns (uint256) {
        return s_pendingLimit;
    }

    function getLimitUpdateTimestamp() external view returns (uint256) {
        return s_limitUpdateTimestamp;
    }

    function getGuardianAddress() external view returns (address) {
        return s_guardian;
    }
}
