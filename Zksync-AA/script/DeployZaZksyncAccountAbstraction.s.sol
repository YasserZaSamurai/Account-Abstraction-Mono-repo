// SPDX-License-Identifier: MIT

pragma solidity 0.8.28;

import {Script, console2} from "forge-std/Script.sol";
import {HelperConfig} from "./HelperConfig.s.sol";
import {ZaZksyncAAFactory} from "../src/ZaZksyncAAFactory.sol";
import {
    L2ContractHelper
} from "foundry-era-contracts/libraries/L2ContractHelper.sol";
/**
@title DeployZaZksyncAccountAbstraction
@notice A script to deploy the AA contract on Zksync.
@notice I will NOT import the ZaZksyncAccountAbstraction contract here as the contract that will be deploying it is the factory.
@notice This script doesn't interact with the wallet directly it only grabs the raw bytecode of the wallet from out/ and hand it to the factory.
 */
contract DeployZaZksyncAccountAbstraction is Script {
    /*////////////////////////////////////// Errors //////////////////////////////////////*/
    error DeployZaZksyncAccountAbstraction__OwnerCanNotBeZeroAddress();

    function run() public returns (HelperConfig, ZaZksyncAAFactory, address) {
        // 1. Intialize the configuration:
        HelperConfig helperConfig = new HelperConfig();
        HelperConfig.NetworkConfig memory config = helperConfig.getConfig();
        if (config.owner == address(0)) {
            revert DeployZaZksyncAccountAbstraction__OwnerCanNotBeZeroAddress();
        }

        // 2. Deploy the factory contract:
        vm.startBroadcast(config.owner);
        ZaZksyncAAFactory factory = new ZaZksyncAAFactory();

        // 3. Prepare the ingredients:
        bytes32 salt = bytes32(uint256(1)); // Giving this specific wallet a unique salt...(1)
        // Grab the raw compiled bytecode of the wallet contract:
        bytes memory bytecode = vm.getCode(
            "src/Zksync/ZaZksyncAccountAbstraction.sol:ZaZksyncAccountAbstraction"
        );
        // Use the official Zksync library to hash the bytecode:
        bytes32 bytecodeHash = L2ContractHelper.hashL2Bytecode(bytecode);
        // Encode the constructor arguments:
        bytes memory constructorInputs = abi.encode(
            config.guardian,
            config.recoveryKey,
            config.dailyLimit
        );
        // 4. Ask the factory to deploy the account:
        address accountAddress = factory.deployAccount(
            salt,
            bytecodeHash,
            constructorInputs
        );
        vm.stopBroadcast();
        // 5. Log the results:
        console2.log("ZaZksyncAAFactory deployed to:", address(factory));
        console2.log("ZaZksyncAccountAbstraction deployed to:", accountAddress);
        return (helperConfig, factory, accountAddress);
    }
}
