// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {Test} from "forge-std/Test.sol";
import {MinimalAccount} from "src/ethereum/MinimalAccount.sol";
import {DeployMinimal} from "script/DeployMinimal.s.sol";
import {HelperConfig} from "script/HelperConfig.s.sol";
import {ERC20Mock} from "@openzeppelin/contracts/mocks/token/ERC20Mock.sol";
import {SendPackedUserOp, PackedUserOperation, IEntryPoint} from "script/SendPackedUserOp.s.sol";
import {ECDSA} from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";
import {MessageHashUtils} from "@openzeppelin/contracts/utils/cryptography/MessageHashUtils.sol";

contract MinimalAccountTest is Test {
    using MessageHashUtils for bytes32;

    HelperConfig helperConfig;
    MinimalAccount minimalAccount;
    ERC20Mock usdc;
    address randomuser = makeAddr("randomuser");
    SendPackedUserOp sendPackedUserOp;

    uint256 constant AMOUNT = 1e18; 
    

    function setUp() public {
        DeployMinimal deployMinimal = new DeployMinimal();
        (helperConfig, minimalAccount) = deployMinimal.deployMinimalAccount();
        usdc = new ERC20Mock();
        sendPackedUserOp = new SendPackedUserOp();
    }

    // USDC Mint
    // msg.sender -> MinimalAccount
    // approve some amount
    // USDC contract
    // come from the entrypoint
    function testOwnerCanExecuteCommands() public {
        // arrange
        assertEq(usdc.balanceOf(address(minimalAccount)), 0);
        address dest = address(usdc);
        uint256 value = 0;
        bytes memory functionData = abi.encodeWithSelector(ERC20Mock.mint.selector, address(minimalAccount), AMOUNT);
        // act
        vm.prank(minimalAccount.owner());
        minimalAccount.execute(dest, value, functionData);
        
        // assert
        assertEq(usdc.balanceOf(address(minimalAccount)), AMOUNT);
    }

    function testNonOwnerCannotExecuteCommands() public {
        // arrange
        assertEq(usdc.balanceOf(address(minimalAccount)), 0);
        address dest = address(usdc);
        uint256 value = 0;
        bytes memory functionData = abi.encodeWithSelector(ERC20Mock.mint.selector, address(minimalAccount), AMOUNT);
        // Act & Assert (Combined using expectRevert)
        vm.prank(randomuser);
        vm.expectRevert(MinimalAccount.MinimalAccount__NotFromEntryPointOrOwner.selector);
        minimalAccount.execute(dest, value, functionData);
    }

    function testRecoverSignedOp() public {
        // Arrange
        assertEq(usdc.balanceOf(address(minimalAccount)), 0);
        address dest = address(usdc);
        uint256 value = 0;
        bytes memory functionData = abi.encodeWithSelector(ERC20Mock.mint.selector, address(minimalAccount), AMOUNT);
        // 2. Define the callData for MinimalAccount.execute
        // This is what the EntryPoint will use to call our smart account
        bytes memory executeCallData = 
            abi.encodeWithSelector(
            MinimalAccount.execute.selector, 
            dest, // dest: the USDC contract
            value, // value: 0, no ETH sent with this call
            functionData // data: the encoded call to usdc.mint
        );
        // 3. Generate the signed PackedUserOperation
        PackedUserOperation memory packedUserOp = sendPackedUserOp.generateSignedUserOperation(
            executeCallData, 
            helperConfig.getConfig(), 
            address(minimalAccount)
        );
        // 4. Get the userOpHash again (as the EntryPoint would calculate it)
        bytes32 userOperationHash = IEntryPoint(helperConfig.getConfig().entryPoint).getUserOpHash(packedUserOp);
        
        // Act
        // Recover the signer's address from the EIP-191 compliant digest and the signature. The digest MUST match what was signed.
        address actualSinger = ECDSA.recover(userOperationHash.toEthSignedMessageHash(), packedUserOp.signature);

        // Assert
        assertEq(actualSinger, minimalAccount.owner());
    }
    
    // 1. Sign user ops
    // 2. Call validate userOps
    // 3. Assert the return is correct 
    function testValidationOfUserOps() public {
        // Arrange
        assertEq(usdc.balanceOf(address(minimalAccount)), 0);
        address dest = address(usdc);
        uint256 value = 0;
        bytes memory functionData = abi.encodeWithSelector(ERC20Mock.mint.selector, address(minimalAccount), AMOUNT);
        // 2. Define the callData for MinimalAccount.execute
        // This is what the EntryPoint will use to call our smart account
        bytes memory executeCallData = 
            abi.encodeWithSelector(
            MinimalAccount.execute.selector, 
            dest, // dest: the USDC contract
            value, // value: 0, no ETH sent with this call
            functionData // data: the encoded call to usdc.mint
        );
        // 3. Generate the signed PackedUserOperation
        PackedUserOperation memory packedUserOp = sendPackedUserOp.generateSignedUserOperation(
            executeCallData, 
            helperConfig.getConfig(), 
            address(minimalAccount)
        );
        // 4. Get the userOpHash again (as the EntryPoint would calculate it)
        bytes32 userOperationHash = IEntryPoint(helperConfig.getConfig().entryPoint).getUserOpHash(packedUserOp);
        uint256 missingAccountFunds = 1e18;

        // Act
        vm.deal(address(minimalAccount), 1e18);
        vm.prank(helperConfig.getConfig().entryPoint);
        uint256 validationData = minimalAccount.validateUserOp(packedUserOp, userOperationHash, missingAccountFunds);
        assertEq(validationData, 0);
    }

    function testEntryPointCanExecuteCommands() public {
        // Arrange
        assertEq(usdc.balanceOf(address(minimalAccount)), 0);
        address dest = address(usdc);
        uint256 value = 0;
        bytes memory functionData = abi.encodeWithSelector(ERC20Mock.mint.selector, address(minimalAccount), AMOUNT);
        // 2. Define the callData for MinimalAccount.execute
        // This is what the EntryPoint will use to call our smart account
        bytes memory executeCallData = 
            abi.encodeWithSelector(
            MinimalAccount.execute.selector, 
            dest, // dest: the USDC contract
            value, // value: 0, no ETH sent with this call
            functionData // data: the encoded call to usdc.mint
        );
        // 3. Generate the signed PackedUserOperation
        PackedUserOperation memory packedUserOp = sendPackedUserOp.generateSignedUserOperation(
            executeCallData, 
            helperConfig.getConfig(), 
            address(minimalAccount)
        );
        // 4. Get the userOpHash again (as the EntryPoint would calculate it)
       // bytes32 userOperationHash = IEntryPoint(helperConfig.getConfig().entryPoint).getUserOpHash(packedUserOp);

        vm.deal(address(minimalAccount), 1e18);

        PackedUserOperation[] memory ops = new PackedUserOperation[](1);
        ops[0] = packedUserOp;

        // Act
        vm.prank(randomuser);
        IEntryPoint(helperConfig.getConfig().entryPoint).handleOps(ops, payable(randomuser));

        // Assert
        assertEq(usdc.balanceOf(address(minimalAccount)), AMOUNT);
    }
}