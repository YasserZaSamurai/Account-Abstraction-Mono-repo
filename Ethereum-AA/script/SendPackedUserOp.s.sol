// SPDX-License-Identifier: MIT

pragma solidity 0.8.28;

import {Script, console2} from "forge-std/Script.sol";
import {
    PackedUserOperation
} from "lib/account-abstraction/contracts/interfaces/PackedUserOperation.sol";
import {
    IEntryPoint
} from "lib/account-abstraction/contracts/interfaces/IEntryPoint.sol";
import {HelperConfig} from "./HelperConfig.s.sol";
import {
    MessageHashUtils
} from "@openzeppelin/contracts/utils/cryptography/MessageHashUtils.sol";

contract SendPackedUserOp is Script {
    using MessageHashUtils for bytes32;

    function generateSignedUserOperation(
        bytes memory callData,
        HelperConfig.NetworkConfig memory config,
        address accountAddress,
        bool needGuardianSignature //Multi-sig toggle
    ) public view returns (PackedUserOperation memory) {
        // 1. Generate the unsigned data:
        uint256 nonce = vm.getNonce(accountAddress);
        PackedUserOperation memory userOp = _generateUnsignedUserOperation(
            callData,
            accountAddress,
            nonce
        );
        // 2. Get user op hash from entry point:
        bytes32 userOpHash = IEntryPoint(config.entryPoint).getUserOpHash(
            userOp
        );
        bytes32 digest = userOpHash.toEthSignedMessageHash(); // To enforce eip-191 standard for enhanced security...

        bytes memory ownerSignature;
        bytes memory guardianSignature;
        // 3. Signing on Anvil with the private keys:
        if (block.chainid == 31337) {
            ownerSignature = _signMessage(digest, config.accountPrivateKey);
            if (needGuardianSignature) {
                guardianSignature = _signMessage(
                    digest,
                    config.guardianPrivateKey
                );
            }
        } else {
            // 4. Signing using key store with the addresses:
            ownerSignature = _signMessage(digest, config.account);
            if (needGuardianSignature) {
                guardianSignature = _signMessage(digest, config.guardian);
            }
        }
        // 5. Packing:
        // Nb.: In a real world implementation the guardian should be signing on a seperate device or app,  but for script and testing purposes we will sign both  here.
        if (needGuardianSignature) {
            userOp.signature = abi.encode(ownerSignature, guardianSignature);
        } else {
            // When only the owner's signature is needed:
            userOp.signature = abi.encode(ownerSignature, hex"");
        }
        return userOp;
    }
    /*////////////////////////////////////////////////// Internal functions //////////////////////////////////////////////*/
    // Nb.: Function overloading the compiler will choose which one to use based on what is passed to it as arguments
    /**
     * @dev This helper function signs the digest and the private key and returns the signature in v, r & s format.
     * @notice  The version that takes an address is for the key store setup.
     * @notice The version that takes a private key is for local testing.
     */
    function _signMessage(
        bytes32 digest,
        uint256 privateKey
    ) internal pure returns (bytes memory) {
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(privateKey, digest);
        return abi.encodePacked(r, s, v);
    }
    function _signMessage(
        bytes32 digest,
        address accountAddress
    ) internal view returns (bytes memory) {
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(accountAddress, digest);
        return abi.encodePacked(r, s, v);
    }

    function _generateUnsignedUserOperation(
        bytes memory callData,
        address sender,
        uint256 nonce
    ) internal pure returns (PackedUserOperation memory) {
        //*** This returns everything in the PackedUserOperation struct except for signature ***\\
        uint128 verificationGasLimit = 16777216;
        uint128 callGasLimit = verificationGasLimit;
        uint128 maxPriorityFeePerGas = 256;
        uint128 maxFeePerGas = maxPriorityFeePerGas;
        return
            PackedUserOperation({
                sender: sender,
                nonce: nonce,
                initCode: hex"",
                callData: callData,
                accountGasLimits: bytes32(
                    (uint256(verificationGasLimit) << 128) | callGasLimit
                ), // Just a method combining these two
                preVerificationGas: verificationGasLimit,
                gasFees: bytes32(
                    (uint256(maxPriorityFeePerGas) << 128) | maxFeePerGas
                ),
                paymasterAndData: hex"", // We didnt set a pay master so empty data is passed here
                signature: hex"" // Signature cannot be returned here so empty slot as well
            });
    }
}
