// SPDX-License-Identifier:MIT

pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {ZaAccountAbstraction} from "../src/ZaAccountAbstraction.sol";
import {HelperConfig} from "../script/HelperConfig.s.sol";
import {
    DeployZaAccountAbstraction
} from "../script/DeployZaAccountAbstraction.s.sol";
import {
    IEntryPoint
} from "lib/account-abstraction/contracts/interfaces/IEntryPoint.sol";
import {
    PackedUserOperation
} from "lib/account-abstraction/contracts/interfaces/PackedUserOperation.sol";
import {
    MessageHashUtils
} from "@openzeppelin/contracts/utils/cryptography/MessageHashUtils.sol";
import {
    SIG_VALIDATION_FAILED,
    SIG_VALIDATION_SUCCESS
} from "lib/account-abstraction/contracts/core/Helpers.sol";

contract TestZaAccountAbstraction is Test {
    using MessageHashUtils for bytes32;

    ZaAccountAbstraction public account;
    HelperConfig public config;
    HelperConfig.NetworkConfig public networkConfig;
    // Keys & addresses:
    address public owner;
    address public guardian;
    address public recoveryKey = makeAddr("recoveryKey");
    uint256 public ownerPrivateKey;
    uint256 public guardianPrivateKey;

    function setUp() public {
        // 1. Setup config & keys:
        config = new HelperConfig();
        networkConfig = config.getConfig();

        owner = networkConfig.account;
        ownerPrivateKey = networkConfig.accountPrivateKey;
        guardian = networkConfig.guardian;
        guardianPrivateKey = networkConfig.guardianPrivateKey;
        // 2. Deploy the wallet:
        vm.startPrank(owner);
        account = new ZaAccountAbstraction(
            networkConfig.entryPoint,
            1 ether, // Daily limit
            guardian,
            recoveryKey
        );
        vm.stopPrank();
        // 3. Fund the wallet to pay for gas  (payPrefund()):
        vm.deal(address(account), 10 ether);
    }
    //* Helper function to create basic user ops:*\\
    function _createBasicUserOp(
        bytes memory callData
    ) internal view returns (PackedUserOperation memory) {
        return
            PackedUserOperation({
                sender: address(account),
                nonce: 0,
                initCode: hex"",
                callData: callData,
                accountGasLimits: bytes32(
                    (uint256(16777216) << 128) | 16777216
                ),
                preVerificationGas: 16777216,
                gasFees: bytes32((uint256(256) << 128) | 256),
                paymasterAndData: hex"",
                signature: hex""
            });
    }

    /*///////////////////////////////// Owner & guardian tests //////////////////////////////////*/
    function testValidateUserOpReturnsSuccessForOnlyOwner() public {
        // 1. Create a dummy trnx (The owner will send 0 ETH to a random address);
        address destination = makeAddr("destination");
        bytes memory callData = abi.encodeWithSelector(
            ZaAccountAbstraction.execute.selector,
            destination,
            0,
            ""
        );
        // 2. Ceate userOp:
        PackedUserOperation memory userOp = _createBasicUserOp(callData);
        //  3. Get the hash from the EntryPoint:
        bytes32 userOpHash = IEntryPoint(networkConfig.entryPoint)
            .getUserOpHash(userOp);
        bytes32 digest = userOpHash.toEthSignedMessageHash();
        // 4. Sign the digest with the Owner  only:
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(ownerPrivateKey, digest);
        bytes memory ownerSignature = abi.encodePacked(r, s, v);
        // 5. Pack the signature with the owner's signature + empty guardian:
        userOp.signature = abi.encode(ownerSignature, hex"");
        // 6. Call the validateUserOp as the EntryPoint:
        vm.prank(networkConfig.entryPoint);
        uint256 validationData = account.validateUserOp(userOp, userOpHash, 0);
        //  7. Assert: this should  return 0 (SIG_VALIDATION_SUCCESS);
        assertEq(validationData, SIG_VALIDATION_SUCCESS);
    }

    function testValidateUserOpReturnsSuccessWithOwnerAndGuardian() public {
        //  1. Create a dummy Trnx:
        address destination = makeAddr("destination");
        bytes memory callData = abi.encodeWithSelector(
            ZaAccountAbstraction.execute.selector,
            destination,
            0,
            ""
        );
        // 2. Create userOp:
        PackedUserOperation memory userOp = _createBasicUserOp(callData);
        // 3. Get the hash from the EntryPoint:
        bytes32 userOpHash = IEntryPoint(networkConfig.entryPoint)
            .getUserOpHash(userOp);
        bytes32 digest = userOpHash.toEthSignedMessageHash();
        // 4. Sign the digest with the owner:
        (uint8 vO, bytes32 rO, bytes32 sO) = vm.sign(ownerPrivateKey, digest);
        bytes memory ownerSignature = abi.encodePacked(rO, sO, vO);
        // 5. Sign the digest with the guardian:
        (uint8 vG, bytes32 rG, bytes32 sG) = vm.sign(
            guardianPrivateKey,
            digest
        );
        bytes memory guardianSignature = abi.encodePacked(rG, sG, vG);
        // 6. Packing the signatures:
        userOp.signature = abi.encode(ownerSignature, guardianSignature);
        // 7. Call validdateUserOp function  with both signatures:
        vm.prank(networkConfig.entryPoint);
        uint256 validationData = account.validateUserOp(userOp, userOpHash, 0);
        // 8. Assert this returns 0 (SIG_VALIDATION_SUCCESS);
        assertEq(validationData, SIG_VALIDATION_SUCCESS);
    }

    function testValidateUserOpReturnsFailureWithFakeGuardian() public {
        //  1. Create a dummy Trnx:
        address destination = makeAddr("destination");
        bytes memory callData = abi.encodeWithSelector(
            ZaAccountAbstraction.execute.selector,
            destination,
            0,
            ""
        );
        // 2. Create userOp:
        PackedUserOperation memory userOp = _createBasicUserOp(callData);
        // 3. Get the hash from the EntryPoint:
        bytes32 userOpHash = IEntryPoint(networkConfig.entryPoint)
            .getUserOpHash(userOp);
        bytes32 digest = userOpHash.toEthSignedMessageHash();
        // 4. Sign the digest with the owner:
        (uint8 vO, bytes32 rO, bytes32 sO) = vm.sign(ownerPrivateKey, digest);
        bytes memory ownerSignature = abi.encodePacked(rO, sO, vO);
        // 5. Sign the digest with the FAKE guardian:
        uint256 fakeGuardianKey = 1234;
        (uint8 vFG, bytes32 rFG, bytes32 sFG) = vm.sign(
            fakeGuardianKey,
            digest
        );
        bytes memory guardianSignature = abi.encodePacked(rFG, sFG, vFG);
        // 6. Packing the signatures:
        userOp.signature = abi.encode(ownerSignature, guardianSignature);
        // 7. Call validdateUserOp function  with both signatures:
        vm.prank(networkConfig.entryPoint);
        uint256 validationData = account.validateUserOp(userOp, userOpHash, 0);
        // 8. Assert this returns 1 (SIG_VALIDATION_FAILED);
        assertEq(validationData, SIG_VALIDATION_FAILED);
    }

    /*///////////////////////////////// Spending limit tests //////////////////////////////////*/
    function testExecuteUnderSpendingLimitSucceeds() public {
        // 1. Setup  destination & amount:
        address destination = makeAddr("destination");
        uint256 amount = 0.5 ether;
        // 2.  Act as the EntryPoint and call execute:
        //  Nb.: limit is checked at the beginning of execute this is why we can bypass the signature verifications:
        vm.prank(networkConfig.entryPoint);
        account.execute(destination, amount, "");
        //  3. Assert: Did the destination receive the amount?
        assertEq(destination.balance, amount);
        // 4. Assert: Did the daily limit change accordingly?
        assertEq(account.getAmountSpentToday(), amount);
    }

    function testExecuteAboveSpendingLimitReverts() public {
        address destination = makeAddr("destination");
        uint256 amount = 1.1 ether;
        vm.prank(networkConfig.entryPoint);
        vm.expectRevert(
            ZaAccountAbstraction
                .ZaAccountAbstraction__ExceedsDailyLimit
                .selector
        );
        account.execute(destination, amount, "");
    }

    function testExecuteMultipleTransactionsAboveLimitReverts() public {
        address destination = makeAddr("destination");
        uint256 amount1 = 0.7 ether;
        uint256 amount2 = 0.5 ether;
        // 1.  Transaction 1:
        vm.prank(networkConfig.entryPoint);
        account.execute(destination, amount1, "");
        assertEq(destination.balance, amount1);
        // 2. Transaction 2:
        vm.prank(networkConfig.entryPoint);
        vm.expectRevert(
            ZaAccountAbstraction
                .ZaAccountAbstraction__ExceedsDailyLimit
                .selector
        );
        account.execute(destination, amount2, "");
    }

    function testLimitResetsSuccessfullyAfter24Hrs() public {
        address destination = makeAddr("destination");
        uint256 amount1 = 0.7 ether;
        uint256 amount2 = 0.5 ether;
        vm.startPrank(networkConfig.entryPoint);
        account.execute(destination, amount1, "");
        assertEq(destination.balance, 0.7 ether);
        vm.warp(block.timestamp + 5 hours);
        vm.expectRevert(
            ZaAccountAbstraction
                .ZaAccountAbstraction__ExceedsDailyLimit
                .selector
        );
        account.execute(destination, amount2, "");
        vm.stopPrank();
        // After 24 hours:
        vm.prank(networkConfig.entryPoint);
        vm.warp(block.timestamp + 25 hours);
        account.execute(destination, amount1, "");
        assertEq(destination.balance, 1.4 ether);
        assertEq(account.getAmountSpentToday(), 0.7 ether);
    }

    /*///////////////////////////////// Emergency recovery tests //////////////////////////////////*/
    function testEmergencyRecoveryRevertsInCaseOfHackingAttempt() public {
        address hacker = makeAddr("hacker");
        address newOwner = makeAddr("newOwner");
        address newGuardian = makeAddr("newGuardian");
        vm.prank(hacker);
        vm.expectRevert(
            ZaAccountAbstraction
                .ZaAccountAbstraction__NotFromRecoveryKey
                .selector
        );
        account.emergencyRecovery(newOwner, newGuardian);
    }

    function testEmergencyRecoverySucceedsWithRecoveryKey() public {
        address newOwner = makeAddr("newOwner");
        address newGuardian = makeAddr("newGuardian");
        vm.prank(recoveryKey);
        account.emergencyRecovery(newOwner, newGuardian);
        // Assertion:
        assertEq(account.owner(), newOwner);
        assertEq(account.getGuardianAddress(), newGuardian);
    }

    /*///////////////////////////////// Time lock tests //////////////////////////////////*/
    function testFinalizeLimitUpdateRevertsIfNoRequestPending() public {
        vm.prank(owner);
        vm.expectRevert(
            ZaAccountAbstraction.ZaAccountAbstraction__NoUpdatePending.selector
        );
        account.finalizeLimitUpdate();
    }

    function testFinalizeLimitUpdateRevertsIfTimeLockIsNotReady() public {
        vm.startPrank(owner);
        account.requestLimitUpdate(5 ether);
        vm.expectRevert(
            ZaAccountAbstraction.ZaAccountAbstraction__TimeLockNotReady.selector
        );
        account.finalizeLimitUpdate();
        vm.stopPrank();
    }

    function testFinalizeLimitUpdateSucceedsAfterTimeLockPasses() public {
        vm.startPrank(owner);
        account.requestLimitUpdate(5 ether);
        vm.warp(block.timestamp + 25 hours);
        account.finalizeLimitUpdate();
        vm.stopPrank();
        assertEq(account.getDailyLimit(), 5 ether);
    }
}
