// SPDX-License-Identifier: MIT

pragma solidity 0.8.28;

import {
    IContractDeployer
} from "foundry-era-contracts/interfaces/IContractDeployer.sol";
// import {L2ContractHelper} from "@foundry-zksync/contracts/L2ContractHelper.sol";

/**
@title ZaZksyncAAFactory
@notice A factory contract to be able to deploy any account on zksync L2 using the ContractDeployer system contract.
@notice This uses the create2Account function.
@notice Used the manual address calculation version and not the L2ContractHelper library version.
 */
contract ZaZksyncAAFactory {
    /*////////////////////////////////////// Errors //////////////////////////////////////*/
    error ZaZksyncAAFactory__DeploymentFailed();
    /*////////////////////////////////////// State Variables //////////////////////////////////////*/
    address constant CONTRACT_DEPLOYER_ADDRESS =
        0x0000000000000000000000000000000000008006;

    /**
    @notice This is the function that actually asks the zkSync network to build your wallet.
    @param salt: This is essentially a random number or ID. If you want to deploy two different wallets using the exact same code, you just change the salt. It prevents address collisions.
    @param bytecodeHash:This tells the deployer which smart contract blueprint to use.
    @param constructorInputs: This is the setup data (e.g., setting the Owner address, the Guardian address, and the initial daily limit).
     */
    function deployAccount(
        bytes32 salt,
        bytes32 bytecodeHash,
        bytes calldata constructorInputs
    ) external returns (address accountAddress) {
        accountAddress = _getAccountAddress(
            salt, // allows the user to have multiple wallets
            bytecodeHash,
            constructorInputs
        );
        (bool success, ) = CONTRACT_DEPLOYER_ADDRESS.call(
            abi.encodeWithSelector(
                IContractDeployer.create2Account.selector,
                salt,
                bytecodeHash,
                constructorInputs,
                1 // Mode 1 = AccountAbstraction & Mode 0 is normal contract
            )
        );
        if (!success) {
            revert ZaZksyncAAFactory__DeploymentFailed();
        }
    }

    // The Automatic address calculation version
    // function deployAccount(
    //     bytes32 salt,
    //     bytes32 bytecodeHash,
    //     bytes calldata constructorInput
    // ) external returns (address accountAddress) {

    //     // Using the Library for "Audit-Safe" address prediction
    //     accountAddress = L2ContractHelper.computeCreate2Address(
    //         address(this),
    //         salt,
    //         bytecodeHash,
    //         keccak256(constructorInput)
    //     );

    //     IContractDeployer(CONTRACT_DEPLOYER_ADDRESS).create2Account(
    //         salt,
    //         bytecodeHash,
    //         constructorInput,
    //         IContractDeployer.AccountAbstractionVersion.Version1
    //     );
    // }
    // Nb.: We will NOT need the getter function in this version as the library will be doing this for us...

    // Nb.: Didn't use the L2ContractHelper library in order to learn how to calculate the address and to avoid any bugs if happened in the library.
    // Nb.: This function resembles what the CREATE2 formula needs the factory address, the bytecode hash & the salt...
    function _getAccountAddress(
        bytes32 salt,
        bytes32 bytecodeHash,
        bytes calldata /*constructorInputs*/ // Commented to satisfy the compiler xD
    ) internal pure returns (address) {
        return
            address(
                uint160(
                    uint256(keccak256(abi.encodePacked(salt, bytecodeHash)))
                )
            );
    }
}
