// SPDX-License-Identifier: MIT

pragma solidity 0.8.28;

//* AA imports: *\\
import {
    IAccount
} from "lib/account-abstraction/contracts/interfaces/IAccount.sol"; // Defines the interface that any smart account must implement for EIP-4337 (mainly validateUserOp).
import {
    IEntryPoint
} from "lib/account-abstraction/contracts/interfaces/IEntryPoint.sol";
import {
    PackedUserOperation
} from "lib/account-abstraction/contracts/interfaces/PackedUserOperation.sol"; // To get the struct defining what we need as data in order to get validated by EntryPoint.
import {
    SIG_VALIDATION_FAILED,
    SIG_VALIDATION_SUCCESS
} from "lib/account-abstraction/contracts/core/Helpers.sol"; // The result codes expected by the EntryPoint (Check Helpers.sol).

//* OZ imports: *\\
import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {
    MessageHashUtils
} from "@openzeppelin/contracts/utils/cryptography/MessageHashUtils.sol"; // To give the correct format of the hash, Formats the hash as an Ethereum Signed Message (adds the \x19Ethereum Signed Message\n32 prefix).
import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol"; // Recovers the signer and verifies the signature.

/**
@title ZaAccountAbstraction
@author Yasser Ibrahim (Za Samurai)
@notice This contract is a simple implementation of an EIP-4337 compliant smart account. It allows the owner to execute transactions and pay for gas fees through the EntryPoint contract. It also implements the validateUserOp function to validate the user operation data and signature, i also added a daily limit for the amount of ETH to be spent, a timelock of 24 hours, a recovery key and a multi signature mechanism for validation. 
 */

contract ZaAccountAbstraction is IAccount, Ownable {
    /*//////////////////////////////////// Errors /////////////////////////////////////////////*/
    error ZaAccountAbstraction__NotFromEntryPointOrOwner();
    error ZaAccountAbstraction__CallFailed(bytes);
    error ZaAccountAbstraction__NotFromEntryPoint();
    error ZaAccountAbstraction__ExceedsDailyLimit();
    error ZaAccountAbstraction__NoUpdatePending();
    error ZaAccountAbstraction__TimeLockNotReady();
    error ZaAccountAbstraction__InvalidGuardianOrRecoveryKeyAddress();
    error ZaAccountAbstraction__NotFromRecoveryKey();

    /*//////////////////////////////////// Events /////////////////////////////////////////////*/
    event LimitUpdateRequested(uint256 newLimit, uint256 effectiveTime);
    event LimitUpdated(uint256 newLimit);
    event AccountRecovered(address newOwner, address newGuardian);
    /*////////////////////////////////////// State Variables //////////////////////////////////////*/
    IEntryPoint private immutable i_entryPoint;
    // Daily spending limit variables:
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
    // Recovery variable in case of an attack:
    address private s_recoveryKey;

    /*//////////////////////////////////// Modifiers ///////////////////////////////////////////*/
    modifier requireFromEntryPointOrOwner() {
        if (msg.sender != address(i_entryPoint) && msg.sender != owner()) {
            revert ZaAccountAbstraction__NotFromEntryPointOrOwner();
        }
        _;
    }

    modifier requireFromEntryPoint() {
        if (msg.sender != address(i_entryPoint)) {
            revert ZaAccountAbstraction__NotFromEntryPoint();
        }
        _;
    }

    /*////////////////////////////////////// Constructor //////////////////////////////////////*/
    constructor(
        address entryPoint,
        uint256 dailyLimit,
        address guardian,
        address recoveryKey
    ) Ownable(msg.sender) {
        // The condition here is to make sure that whoever is the owner of this contract signs the transactions.
        // Nb.: U can transfer the ownership of this contract using the transferOwnership function from Ownable contract.
        if (guardian == address(0) || recoveryKey == address(0)) {
            revert ZaAccountAbstraction__InvalidGuardianOrRecoveryKeyAddress();
        }
        i_entryPoint = IEntryPoint(entryPoint);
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
    @notice This function executes the transaction by the owner or the entryPoint after the validation.
    @param destination The address of the contract to call.
    @param value The amount of ETH to send.
    @param functionData The data needed by the EVM to execute the trnx.
     */
    function execute(
        address destination,
        uint256 value,
        bytes calldata functionData
    ) external requireFromEntryPointOrOwner {
        if (msg.sender == address(i_entryPoint)) {
            _updateAndCheckSpendingLimit(value);
        }

        (bool success, bytes memory result) = destination.call{value: value}(
            functionData
        );
        if (!success) {
            revert ZaAccountAbstraction__CallFailed(result);
        }
    }

    /**
    @notice This function checks if the userOp data is valid and prepay the gas fees to the EntryPoint contract.
    @param userOp The packed user operation data (From PackedUserOperation struct).
    @param userOpHash The exact fingerprint of the userOp data, this is calculated by the EntryPoint to be used alongside userOp for signature verification.
    @param missingAccountFunds The amount missing from Ur account in order to pay for the trnx.
    Nb.: EntryPoint calculates the maximum amount of ETH needed for this operation to proceed any extra amount above what u should pay is refunded back to U.
    */
    function validateUserOp(
        PackedUserOperation calldata userOp,
        bytes32 userOpHash,
        uint256 missingAccountFunds
    ) external requireFromEntryPoint returns (uint256 validationData) {
        validationData = _validateSignature(userOp, userOpHash);

        _payPrefund(missingAccountFunds);
    }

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
            revert ZaAccountAbstraction__NoUpdatePending();
        }
        if (block.timestamp < s_limitUpdateTimestamp) {
            revert ZaAccountAbstraction__TimeLockNotReady();
        }
        s_dailyLimit = s_pendingLimit;
        s_limitUpdateTimestamp = 0;
        emit LimitUpdated(s_dailyLimit);
    }

    /**
     * @notice An emergency backdoor in case of any attack, this resets the main owner and the secondary account guardian
     * @param newOwner The new main signer
     * @param newGuardian The new secondary signing address
     */
    function emergencyRecovery(address newOwner, address newGuardian) external {
        // 1. Strict the access to the offline recovery address:
        if (msg.sender != s_recoveryKey) {
            revert ZaAccountAbstraction__NotFromRecoveryKey();
        }
        // 2. Prevent burning the wallet:
        if (newOwner == address(0) || newGuardian == address(0)) {
            revert ZaAccountAbstraction__InvalidGuardianOrRecoveryKeyAddress();
        }
        // 3. Transfering the ownership to the new owner... will use Openzeppelin's _transferOwnership function:
        _transferOwnership(newOwner);
        s_guardian = newGuardian;
        emit AccountRecovered(newOwner, newGuardian);
    }

    /*//////////////////////////////////// Internal Functions ///////////////////////////////////////////*/
    /**
    @notice This function gets the signed hash and uses it to recover the signer's address and compare it to the owner's if it doesn't match it returns SIG_VALIDATION_FAILED otherwise it returns SIG_VALIDATION_SUCCESS.
    @param userOp The packed user operation data (From PackedUserOperation struct).
    @param userOpHash The exact fingerprint of the userOp data, this is calculated by the EntryPoint to be used alongside userOp for signature verification.
    Nb.: Switched to standard abi.encode (in script) and abi.decode (in contract). Previously, using abi.encodePacked forced us to use low-level assembly to manually slice exactly 130 bytes of memory, which would revert if the length changed, Standard ABI encoding includes dynamic length/offset metadata, allowing us to safely pass an empty array (hex"") when the guardian signature isn't needed, without crashing the contract. Trade-off: This is slightly more expensive in gas due to the extra structural data in the calldata.
     */

    function _validateSignature(
        PackedUserOperation calldata userOp,
        bytes32 userOpHash
    ) internal view returns (uint256 validationData) {
        // 1. The Anti-phishing mechanism (EIP-191 hash): It adds this prefix \x19Ethereum Signed Message:\n32 to the hash in order to prevent signing the raw hash which can be used malicously and trick the user and take away all of his balance.
        bytes32 ethSignedMessageHash = MessageHashUtils.toEthSignedMessageHash(
            userOpHash
        );
        // 2. Decode the signature:
        // Nb.: As i used abi.encode in the script i can simply decode it here using abi.decode:
        (bytes memory ownerSig, bytes memory guardianSig) = abi.decode(
            userOp.signature,
            (bytes, bytes)
        );
        // 3. Recover and validate the owner (Always required):
        address recoveredOwner = ECDSA.recover(ethSignedMessageHash, ownerSig);
        if (recoveredOwner != owner() || recoveredOwner == address(0)) {
            return SIG_VALIDATION_FAILED;
        }
        // 4. Recover and validate the guardian (Only if needed):
        if (guardianSig.length > 0) {
            address recoveredGuardian = ECDSA.recover(
                ethSignedMessageHash,
                guardianSig
            );
            if (
                recoveredGuardian != s_guardian ||
                recoveredGuardian == address(0)
            ) {
                return SIG_VALIDATION_FAILED;
            }
        }
        return SIG_VALIDATION_SUCCESS;
    }
    // function _validateSignature(
    //     PackedUserOperation calldata userOp,
    //     bytes32 userOpHash
    // ) internal view returns (uint256 validationData) {
    //     // The Anti-phishing mechanism (EIP-191 hash): It adds this prefix \x19Ethereum Signed Message:\n32 to the hash in order to prevent signing the raw hash which can be used malicously and trick the user and take away all of his balance.
    //     bytes32 ethSignedMessageHash = MessageHashUtils.toEthSignedMessageHash(
    //         userOpHash
    //     );
    //     // Split the 130 bytes into 65 bytes parts:
    //     (bytes memory ownerSig, bytes memory guardianSig) = _splitSignatures(
    //         userOp.signature
    //     );
    //     // Recover both signers:
    //     address recoveredOwner = ECDSA.recover(ethSignedMessageHash, ownerSig);
    //     address recoveredGuardian = ECDSA.recover(
    //         ethSignedMessageHash,
    //         guardianSig
    //     );

    //     // The cryptography ECDSA (Elliptic Curve Digital Signature Algorithm):
    //     if (
    //         recoveredOwner != owner() ||
    //         recoveredGuardian != s_guardian ||
    //         recoveredOwner == address(0) ||
    //         recoveredGuardian == address(0)
    //     ) {
    //         return SIG_VALIDATION_FAILED;
    //     }
    //     return SIG_VALIDATION_SUCCESS;
    // }

    /**
    @notice This function pays any missing amount of gas to the EntryPoint in order to proceed with the operation.
    @param missingAccountFunds The amount missing from Ur account in order to pay for the trnx.
    Nb.: U can think of this function as the Automatic Toll Booth
     */
    function _payPrefund(uint256 missingAccountFunds) internal {
        if (missingAccountFunds != 0) {
            (bool success, ) = payable(msg.sender).call{ // msg.sender here is the EntryPoint contract.
                value: missingAccountFunds,
                gas: type(uint256).max // As much gas as possible in order to prevent revert because of gas insufficiency.
            }("");
            (success); // Ignore failure as the EntryPoint will handle it.
        }
    }

    /**
     * @notice Resets the daily spending counter if midnight UTC has passed and checks if the current
     * transaction exceeds the remaining daily limit.
     * @dev This function uses a fixed-window reset (Midnight UTC) to ensure predictable user experience.
     * @param _value The total cost (Value only for ETH) of the current transaction.
     */
    function _updateAndCheckSpendingLimit(uint256 _value) internal {
        // Check if 24 hours passed:
        uint256 currentDayTimestamp = (block.timestamp / SECONDS_IN_A_DAY) *
            SECONDS_IN_A_DAY;

        if (currentDayTimestamp > s_lastResetTime) {
            s_amountSpentToday = 0;
            s_lastResetTime = currentDayTimestamp;
        }

        if (s_amountSpentToday + _value > s_dailyLimit) {
            revert ZaAccountAbstraction__ExceedsDailyLimit();
        }
        s_amountSpentToday += _value;
    }

    // /**
    //  * @dev Splits a 130-byte concatenated signature into two 65-byte signatures.
    //  * @param signatures The concatenated 130 bytes (Owner Sig + Guardian Sig).
    //  * @return ownerSig The first 65 bytes.
    //  * @return guardianSig The second 65 bytes.
    //  * @notice This function can use either memory or calldata
    //  * @notice Using memory will use more gas but it is more flexible to use and more interactive plus being more secure to not over write any data
    //  * @notice while using calldata is cheaper and practical if u will not grab any data from memory
    //  * @notice I wrote the function in both methods but ill be commenting the memory method for gas efficency
    //  */

    // function _splitSignatures(
    //     bytes calldata signatures
    // ) internal pure returns (bytes memory ownerSig, bytes memory guardianSig) {
    //     // Ensure the signature input is 130 bytes:
    //     require(signatures.length == 130, "Invalid signature length");
    //     // 130 bytes for the dual sig:
    //     ownerSig = new bytes(65);
    //     guardianSig = new bytes(65);
    //     assembly {
    //         // signatures.offset points to the start of the actual data in calldata
    //         let dataStart := signatures.offset
    //         // Copy the first 65 bytes to ownerSig
    //         // Skipping the first 32 bytes (The length) in order to write directly to it's data
    //         calldatacopy(add(ownerSig, 0x20), dataStart, 65)

    //         // Copy the second 65 bytes to guardianSig
    //         // Skipping the length as usual
    //         calldatacopy(add(guardianSig, 0x20), add(dataStart, 65), 65)
    //     }
    // }

    // The memory version:
    // function _splitSignatures(
    //     bytes memory signatures
    // ) internal pure returns (bytes memory ownerSig, bytes memory guardianSig) {
    //     // Ensure the signature input is 130 bytes:
    //     require(signatures.length == 130, "Invalid signature length");
    //     // 130 bytes for the dual sig.:
    //     ownerSig = new bytes(65);
    //     guardianSig = new bytes(65);

    //     assembly {
    //         // signatures is the pointer to the memory location
    //         // Skipping the first 32 bytes which represent the length
    //         let dataStart := add(signatures, 0x20) // 0x20 = 32 bytes

    //         // 1. Copy the first 65 bytes to ownerSig
    //         // Skipping the length in order to write to it's data area
    //         let ownerData := add(ownerSig, 0x20) // 0x20 = 32 bytes
    //         // mload reads 32 bytes at a time
    //         mstore(ownerData, mload(dataStart)) // bytes 0-31
    //         mstore(add(ownerData, 0x20), mload(add(dataStart, 0x20))) // bytes 32-63
    //         mstore8(add(ownerData, 0x40), byte(0, mload(add(dataStart, 0x40)))) // byte 64

    //         // 2. Copy the second 65 bytes to guardianSig:
    //         let guardianData := add(guardianSig, 0x20)
    //         let secondSigStart := add(dataStart, 65)
    //         // mload reads 32 bytes at a time
    //         mstore(guardianData, mload(secondSigStart)) // bytes 65-96
    //         mstore(add(guardianData, 0x20), mload(add(secondSigStart, 0x20))) // bytes 97-128
    //         mstore8(
    //             add(guardianData, 0x40),
    //             byte(0, mload(add(secondSigStart, 0x40))) // byte 129
    //         )
    //     }
    // }

    /*///////////////////////////////////// Getters //////////////////////////////////////////////*/
    function getEntryPoint() external view returns (address) {
        return address(i_entryPoint);
    }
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
