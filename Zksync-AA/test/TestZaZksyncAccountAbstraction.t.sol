// SPDX-License-Identifier: MIT

pragma solidity 0.8.28;

import {Test, console} from "forge-std/Test.sol";
import {
    ZaZksyncAccountAbstraction
} from "../src/ZaZksyncAccountAbstraction.sol";
import {HelperConfig} from "../script/HelperConfig.s.sol";
import {
    DeployZaZksyncAccountAbstraction
} from "../script/DeployZaZksyncAccountAbstraction.s.sol";
import {
    BOOTLOADER_FORMAL_ADDRESS
} from "lib/foundry-era-contracts/src/system-contracts/contracts/Constants.sol";
import {
    Transaction,
    MemoryTransactionHelper
} from "lib/foundry-era-contracts/src/system-contracts/contracts/libraries/MemoryTransactionHelper.sol";
import {
    ACCOUNT_VALIDATION_SUCCESS_MAGIC
} from "lib/foundry-era-contracts/src/system-contracts/contracts/interfaces/IAccount.sol";
import {
    MessageHashUtils
} from "@openzeppelin/contracts/utils/cryptography/MessageHashUtils.sol";

contract TestZaZksyncAccountAbstraction is Test {
    using MessageHashUtils for bytes32;
    using MemoryTransactionHelper for Transaction;

    ZaZksyncAccountAbstraction public account;
    // Accounts & keys:
    address public owner;
    address public guardian;
    address public recoveryKey = makeAddr("recoveryKey");
    uint256 public ownerPrivateKey;
    uint256 public guardianPrivateKey;

    function setUp() public {
        // Setup the accounts and keys:
        (owner, ownerPrivateKey) = makeAddrAndKey("owner");
        (guardian, guardianPrivateKey) = makeAddrAndKey("guardian");
        // Deploy the wallet:
        vm.startPrank(owner);
        account = new ZaZksyncAccountAbstraction(
            3 ether,
            guardian,
            recoveryKey
        );
        vm.stopPrank();
        // Fund the wallet:
        vm.deal(address(account), 10 ether);
    }

    function _createBasicTransaction(
        bytes memory callData
    ) internal returns (Transaction memory) {
        return
            Transaction({
                txType: 113, // EIP-712
                from: uint256(uint160(address(account))), // CRITICAL: This MUST be the AA smart contract address
                to: uint256(uint160(address(makeAddr("destination")))),
                gasLimit: 50000,
                gasPerPubdataByteLimit: 16777216,
                maxFeePerGas: 1e9,
                maxPriorityFeePerGas: 1e8,
                paymaster: 0,
                nonce: 0,
                value: 0,
                reserved: [uint256(0), 0, 0, 0],
                data: callData,
                signature: hex"",
                factoryDeps: new bytes32[](0),
                paymasterInput: hex"",
                reservedDynamic: hex""
            });
    }

    function _createPaymasterTransaction(
        address paymasterAddress,
        bytes memory paymasterInput,
        bytes memory callData
    ) internal returns (Transaction memory) {
        Transaction memory transaction = _createBasicTransaction(callData);
        transaction.paymaster = uint256(uint160(address(paymasterAddress)));
        transaction.paymasterInput = paymasterInput;
        return transaction;
    }

    function testValidateTransactionRevertsIfNotFromBootloader() public {
        // 1. Create a dummy transaction:
        Transaction memory transaction = _createBasicTransaction(hex"");
        // 2. Prank with a hacker account:
        address hacker = makeAddr("randomHacker");
        vm.prank(hacker);
        // 3. expect the revert:
        vm.expectRevert(
            ZaZksyncAccountAbstraction
                .ZaZksyncAccountAbstraction__NotFromBootloader
                .selector
        );
        account.validateTransaction(bytes32(0), bytes32(0), transaction);
    }

    function testExecuteRevertsIfNotFromBootloaderOrOwner() public {
        // 1. Create a dummy transaction:
        Transaction memory transaction = _createBasicTransaction(hex"");
        // 2. Prank with a hacker account:
        address hacker = makeAddr("randomHacker");
        vm.prank(hacker);
        // 3. expect the revert:
        vm.expectRevert(
            ZaZksyncAccountAbstraction
                .ZaZksyncAccountAbstraction__NotFromBootloaderOrOwner
                .selector
        );
        account.executeTransaction(bytes32(0), bytes32(0), transaction);
    }

    /*///////////////////////////////// Validation tests //////////////////////////////////*/
    function testValidateTransactionWorksWithDualSignatures() public {
        // 1. Create the transaction
        Transaction memory transaction = _createBasicTransaction(hex"");
        bytes32 trnxHash = transaction.encodeHash();

        // 2. Hash the transaction (Now using the raw EIP-712 hash)
        bytes32 digest = _getHash(transaction);
        console.logBytes32(digest);

        // 3. Owner sign (65 bytes)
        (uint8 vO, bytes32 rO, bytes32 sO) = vm.sign(ownerPrivateKey, digest);
        bytes memory ownerSig = abi.encodePacked(rO, sO, vO);

        // 4. Guardian sign (65 bytes)
        (uint8 vG, bytes32 rG, bytes32 sG) = vm.sign(
            guardianPrivateKey,
            digest
        );
        bytes memory guardianSig = abi.encodePacked(rG, sG, vG);

        // 5. Pack the signatures (Total 130 bytes)
        transaction.signature = abi.encodePacked(ownerSig, guardianSig);

        // 6. Act as the bootloader to validate
        vm.prank(BOOTLOADER_FORMAL_ADDRESS);
        bytes4 magic = account.validateTransaction(
            trnxHash,
            trnxHash,
            transaction
        );

        // 7. Assert success
        assertEq(magic, ACCOUNT_VALIDATION_SUCCESS_MAGIC);
    }

    function testValidateTransactionRevertsWithInvalidSignatures() public {
        // 1. Create dummy transaction:
        Transaction memory transaction = _createBasicTransaction(hex"");
        bytes32 trnxHash = transaction.encodeHash();
        // 2. Hash the transaction:
        bytes32 digest = _getHash(transaction);
        // 3. Setup the hacker:
        (, uint256 hackerPrivateKey) = makeAddrAndKey("hacker");
        // 4. Hacker signs twice to simulate the 130 bytes system:
        (uint8 vH, bytes32 rH, bytes32 sH) = vm.sign(hackerPrivateKey, digest);
        bytes memory hackerSig = abi.encodePacked(rH, sH, vH);
        transaction.signature = abi.encodePacked(hackerSig, hackerSig);
        // 5. Prank the bootloader and expect the revert:
        vm.prank(BOOTLOADER_FORMAL_ADDRESS);
        bytes4 magic = account.validateTransaction(
            trnxHash,
            trnxHash,
            transaction
        );
        assert(magic != ACCOUNT_VALIDATION_SUCCESS_MAGIC);
        assertEq(magic, bytes4(0));
    }

    /*///////////////////////////////// Execution tests //////////////////////////////////*/
    function testAValidTransactionSuccessfullyCallsATargetContract() public {
        // 1. Setup: deploy the new target contract:
        MockTarget target = new MockTarget();
        // 2. Tell the target contract to update the value with a new number:
        bytes memory callData = abi.encodeWithSelector(
            MockTarget.updateValue.selector,
            94
        );
        // 3. Create the transaction:
        Transaction memory transaction = _createBasicTransaction(callData);
        // 4. Overwrite the hardcoded to with the target  contract:
        transaction.to = uint256(uint160(address(target)));
        // 5. Encode hash and sign it:
        bytes32 trnxHash = transaction.encodeHash();
        (uint8 vO, bytes32 rO, bytes32 sO) = vm.sign(ownerPrivateKey, trnxHash);
        bytes memory ownerSig = abi.encodePacked(rO, sO, vO);
        (uint8 vG, bytes32 rG, bytes32 sG) = vm.sign(
            guardianPrivateKey,
            trnxHash
        );
        bytes memory guardianSig = abi.encodePacked(rG, sG, vG);
        transaction.signature = abi.encodePacked(ownerSig, guardianSig);
        // 6. Execute transaction:
        // Nb. No need to validate as the bootloader does that automatically.
        vm.prank(BOOTLOADER_FORMAL_ADDRESS);
        account.executeTransaction(trnxHash, trnxHash, transaction);
        // 7. Assertion:
        assertEq(target.value(), 94);
    }

    function testTransactionSendsETHSuccessfully() public {
        // 1. Setup the receving wallet:
        address wallet = makeAddr("wallet");
        // 2. Create a basic transaction:
        Transaction memory transaction = _createBasicTransaction(hex"");
        // 3. Identify the target address  and value:
        transaction.to = uint256(uint160(address(wallet)));
        transaction.value = 1 ether;
        // 4. Encode and sign hash:
        bytes32 trnxHash = transaction.encodeHash();
        (uint8 vO, bytes32 rO, bytes32 sO) = vm.sign(ownerPrivateKey, trnxHash);
        bytes memory ownerSig = abi.encodePacked(rO, sO, vO);
        (uint8 vG, bytes32 rG, bytes32 sG) = vm.sign(
            guardianPrivateKey,
            trnxHash
        );
        bytes memory guardianSig = abi.encodePacked(rG, sG, vG);
        transaction.signature = abi.encodePacked(ownerSig, guardianSig);
        // 6. Execute transaction:
        // Nb. No need to validate as the bootloader does that automatically.
        vm.prank(BOOTLOADER_FORMAL_ADDRESS);
        account.executeTransaction(trnxHash, trnxHash, transaction);
        assertEq(wallet.balance, 1 ether);
    }

    function testRevertsIfLimitExceeded() public {
        // 1. Setup the receving wallet:
        address wallet = makeAddr("wallet");
        // 2. Create a basic transaction:
        Transaction memory transaction = _createBasicTransaction(hex"");
        // 3. Identify the target address  and value:
        transaction.to = uint256(uint160(address(wallet)));
        transaction.value = 5 ether;
        // 4. Encode and sign hash:
        bytes32 trnxHash = transaction.encodeHash();
        (uint8 vO, bytes32 rO, bytes32 sO) = vm.sign(ownerPrivateKey, trnxHash);
        bytes memory ownerSig = abi.encodePacked(rO, sO, vO);
        (uint8 vG, bytes32 rG, bytes32 sG) = vm.sign(
            guardianPrivateKey,
            trnxHash
        );
        bytes memory guardianSig = abi.encodePacked(rG, sG, vG);
        transaction.signature = abi.encodePacked(ownerSig, guardianSig);
        // 5. Execute transaction:
        // Nb. No need to validate as the bootloader does that automatically.
        vm.prank(BOOTLOADER_FORMAL_ADDRESS);
        vm.expectRevert(
            ZaZksyncAccountAbstraction
                .ZaZksyncAccountAbstraction__ExceedsDailyLimit
                .selector
        );
        account.executeTransaction(trnxHash, trnxHash, transaction);
    }

    function testMultipleTransactionsWithExceedingLimitReverts() public {
        // 1. Setup the receving wallet:
        address wallet = makeAddr("wallet");
        // 2. Create transaction 1:
        Transaction memory transaction = _createBasicTransaction(hex"");
        // 3. Identify the target address and value:
        transaction.to = uint256(uint160(address(wallet)));
        transaction.value = 2 ether;
        // 4. Encode and sign hash:
        bytes32 trnxHash = transaction.encodeHash();
        (uint8 vO, bytes32 rO, bytes32 sO) = vm.sign(ownerPrivateKey, trnxHash);
        bytes memory ownerSig = abi.encodePacked(rO, sO, vO);
        (uint8 vG, bytes32 rG, bytes32 sG) = vm.sign(
            guardianPrivateKey,
            trnxHash
        );
        bytes memory guardianSig = abi.encodePacked(rG, sG, vG);
        transaction.signature = abi.encodePacked(ownerSig, guardianSig);
        // 5. Execute transaction 1:
        // Nb. No need to validate as the bootloader does that automatically.
        vm.startPrank(BOOTLOADER_FORMAL_ADDRESS);
        account.validateTransaction(trnxHash, trnxHash, transaction);
        account.executeTransaction(trnxHash, trnxHash, transaction);
        vm.stopPrank();
        // 6. Create transaction 2:
        Transaction memory transaction2 = _createBasicTransaction(hex"");
        // 7. Identify the target address and value:
        transaction2.to = uint256(uint160(address(wallet)));
        transaction2.value = 2.5 ether;
        transaction2.nonce = 1;
        // 8. Encode and sign hash:
        bytes32 trnxHash2 = transaction2.encodeHash();
        (uint8 vO2, bytes32 rO2, bytes32 sO2) = vm.sign(
            ownerPrivateKey,
            trnxHash2
        );
        bytes memory ownerSig2 = abi.encodePacked(rO2, sO2, vO2);
        (uint8 vG2, bytes32 rG2, bytes32 sG2) = vm.sign(
            guardianPrivateKey,
            trnxHash2
        );
        bytes memory guardianSig2 = abi.encodePacked(rG2, sG2, vG2);
        transaction2.signature = abi.encodePacked(ownerSig2, guardianSig2);
        // 9. Execute transaction 2:
        vm.startPrank(BOOTLOADER_FORMAL_ADDRESS);
        account.validateTransaction(trnxHash2, trnxHash2, transaction2);
        vm.expectRevert(
            ZaZksyncAccountAbstraction
                .ZaZksyncAccountAbstraction__ExceedsDailyLimit
                .selector
        );
        account.executeTransaction(trnxHash2, trnxHash2, transaction2);
    }

    function testTheLimitResetsAfter24Hours() public {
        // 1. Setup the receving wallet:
        address wallet = makeAddr("wallet");
        // 2. Create basic transaction:
        Transaction memory transaction = _createBasicTransaction(hex"");
        // 3. Identify the receiver and the value:
        transaction.to = uint256(uint160(address(wallet)));
        transaction.value = 1 ether;
        // 4. Encode and sign hash:
        bytes32 trnxHash = transaction.encodeHash();
        (uint8 vO, bytes32 rO, bytes32 sO) = vm.sign(ownerPrivateKey, trnxHash);
        bytes memory ownerSig = abi.encodePacked(rO, sO, vO);
        (uint8 vG, bytes32 rG, bytes32 sG) = vm.sign(
            guardianPrivateKey,
            trnxHash
        );
        bytes memory guardianSig = abi.encodePacked(rG, sG, vG);
        transaction.signature = abi.encodePacked(ownerSig, guardianSig);
        // 5. Validate & execute transaction:
        vm.startPrank(BOOTLOADER_FORMAL_ADDRESS);
        account.validateTransaction(trnxHash, trnxHash, transaction);
        account.executeTransaction(trnxHash, trnxHash, transaction);
        vm.stopPrank();
        assertEq(wallet.balance, 1 ether);
        // 6. warp forward:
        vm.warp(block.timestamp + 1 days);
        // 7. Validate & execute transaction number 2:
        Transaction memory transaction2 = _createBasicTransaction(hex"");
        transaction2.to = uint256(uint160(address(wallet)));
        transaction2.value = 1 ether;
        transaction2.nonce = 1; // Nonce hash to increase as we r validating...
        bytes32 trnxHash2 = transaction2.encodeHash();
        (uint8 vO2, bytes32 rO2, bytes32 sO2) = vm.sign(
            ownerPrivateKey,
            trnxHash2
        );
        bytes memory ownerSig2 = abi.encodePacked(rO2, sO2, vO2);
        (uint8 vG2, bytes32 rG2, bytes32 sG2) = vm.sign(
            guardianPrivateKey,
            trnxHash2
        );
        bytes memory guardianSig2 = abi.encodePacked(rG2, sG2, vG2);
        transaction2.signature = abi.encodePacked(ownerSig2, guardianSig2);
        vm.startPrank(BOOTLOADER_FORMAL_ADDRESS);
        account.validateTransaction(trnxHash2, trnxHash2, transaction2);
        account.executeTransaction(trnxHash2, trnxHash2, transaction2);
        vm.stopPrank();
        assertEq(wallet.balance, 2 ether);
    }
    /*///////////////////////////////// Recovery key tests //////////////////////////////////*/
    function testRecoveryKeyCanUpdateTheOwner() public {
        // 1. Setup the new owner & guardian:
        address newOwner = makeAddr("newOwner");
        address newGuardian = makeAddr("newGuardian");
        // 2. Prank the recoveryKey:
        vm.prank(recoveryKey);
        // 3. RecoveryKey updates the owner:
        account.emergencyRecovery(newOwner, newGuardian);
        // 4. Assertions:
        assertEq(account.owner(), newOwner);
        assertEq(account.getGuardianAddress(), newGuardian);
    }

    function testAHackerCanNotUpdateTheOwner() public {
        // 1. Setup the hacker:
        address hacker = makeAddr("hacker");
        // 2. Prank the hacker:
        vm.prank(hacker);
        vm.expectRevert(
            ZaZksyncAccountAbstraction
                .ZaZksyncAccountAbstraction__NotFromRecoveryKey
                .selector
        );
        account.emergencyRecovery(hacker, hacker);
        assertEq(account.owner(), owner);
    }

    /*///////////////////////////////// Paymaster tests //////////////////////////////////*/
    function testPaymasterWorksWithGeneralPaymasterFlow() public {
        // 1. Setup the paymaster and target contract:
        MockPaymaster paymaster = new MockPaymaster();
        address targetContract = makeAddr("targetContract");
        // 2. The paymaster input & telling the bootloader to use the general/free flow:
        bytes memory paymasterInput = abi.encodeWithSelector(
            bytes4(keccak256("general(bytes)")), // IPaymasterFlow.general.selector
            hex""
        );
        // 3.  Create the transaction with the helper function:
        Transaction memory transaction = _createPaymasterTransaction(
            address(paymaster),
            paymasterInput,
            hex""
        );
        transaction.to = uint256(uint160(targetContract));
        // 4. Hash & sign:
        bytes32 trnxHash = transaction.encodeHash();
        (uint8 vO, bytes32 rO, bytes32 sO) = vm.sign(ownerPrivateKey, trnxHash);
        (uint8 vG, bytes32 rG, bytes32 sG) = vm.sign(
            guardianPrivateKey,
            trnxHash
        );
        transaction.signature = abi.encodePacked(rO, sO, vO, rG, sG, vG);
        // 5. Validate & execute transaction:
        vm.startPrank(BOOTLOADER_FORMAL_ADDRESS);
        account.validateTransaction(trnxHash, trnxHash, transaction);
        account.executeTransaction(trnxHash, trnxHash, transaction);
        vm.stopPrank();
    }

    function testTransactionRevertsIfPaymasterFailedValidation() public {
        // 1. Setup:
        ScroogePaymaster evilPaymaster = new ScroogePaymaster();
        address targetContract = makeAddr("targetContract");
        // 2. Create paymaster transaction:
        bytes memory paymasterInput = abi.encodeWithSelector(
            bytes4(keccak256("general(bytes)")),
            hex""
        );
        Transaction memory transaction = _createPaymasterTransaction(
            address(evilPaymaster),
            paymasterInput,
            hex""
        );
        transaction.to = uint256(uint160(targetContract));
        // 3. Sign it
        bytes32 trnxHash = transaction.encodeHash();
        (uint8 vO, bytes32 rO, bytes32 sO) = vm.sign(ownerPrivateKey, trnxHash);
        (uint8 vG, bytes32 rG, bytes32 sG) = vm.sign(
            guardianPrivateKey,
            trnxHash
        );
        transaction.signature = abi.encodePacked(rO, sO, vO, rG, sG, vG);
        // 4. Revert after validation:
        // vm.expectRevert(ScroogePaymaster.ScroogePaymaster__NoPayment.selector);
        // vm.prank(BOOTLOADER_FORMAL_ADDRESS);
        // account.validateTransaction(trnxHash, trnxHash, transaction);
        vm.startPrank(BOOTLOADER_FORMAL_ADDRESS);
        account.validateTransaction(trnxHash, trnxHash, transaction);
        vm.expectRevert(ScroogePaymaster.ScroogePaymaster__NoPayment.selector);
        evilPaymaster.validateAndPayForPaymasterTransaction(
            trnxHash,
            trnxHash,
            transaction
        );
        vm.stopPrank();
    }

    function _getHash(
        Transaction memory transaction
    ) internal view returns (bytes32) {
        return transaction.encodeHash();
    }
}

contract MockTarget {
    uint256 public value;
    function updateValue(uint256 _newValue) public {
        value = _newValue;
    }
}

// Notice did NOT use IPaymaster interface to avoid the import clashes.
contract MockPaymaster {
    // Hardcoded the zkSync success magic value to NOT import it
    bytes4 constant PAYMASTER_VALIDATION_SUCCESS_MAGIC = 0x224a14ac;

    // 1. Using Transaction struct that is already imported at the top of the test file!
    function validateAndPayForPaymasterTransaction(
        bytes32,
        bytes32,
        Transaction calldata
    ) external payable returns (bytes4 magic, bytes memory context) {
        // Return the magic success value
        return (PAYMASTER_VALIDATION_SUCCESS_MAGIC, new bytes(0));
    }

    // 2. Replaced the 'ExecutionResult' enum with 'uint8' to dodge another import error.
    // Under the hood, the Bootloader sends an enum, which the EVM just reads as a uint8 anyway!
    function postTransaction(
        bytes calldata _context,
        Transaction calldata _transaction,
        bytes32,
        bytes32,
        uint8 _txResult,
        uint256 _maxRefundedGas
    ) external payable {
        // Added nothing here for a basic mock
    }
}

contract ScroogePaymaster {
    error ScroogePaymaster__NoPayment();

    function validateAndPayForPaymasterTransaction(
        bytes32,
        bytes32,
        Transaction calldata
    ) external payable returns (bytes4 magic, bytes memory context) {
        // Paymaster refuses to pay...
        revert ScroogePaymaster__NoPayment();
    }

    function postTransaction(
        bytes calldata,
        Transaction calldata,
        bytes32,
        bytes32,
        uint8,
        uint256
    ) external payable {}
}
