// SPDX-License-Identifier: MIT

pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import {NoirToken} from "src/noirve/NoirToken.sol";

contract NoirTokenTest is Test {
    NoirToken t;
    address treasury = makeAddr("treasury");
    address bob = makeAddr("bob");

    function setUp() public {
        t = new NoirToken(treasury, 1_000_000_000e18);
    }

    function test_Metadata() public view {
        assertEq(t.name(), "NOIRVE");
        assertEq(t.symbol(), "NOIR");
        assertEq(t.decimals(), 18);
        assertEq(t.totalSupply(), 1_000_000_000e18);
        assertEq(t.balanceOf(treasury), 1_000_000_000e18);
    }

    function test_TransferHasNoTax(uint256 amount) public {
        amount = bound(amount, 1, 1_000_000_000e18);
        vm.prank(treasury);
        t.transfer(bob, amount);
        assertEq(t.balanceOf(bob), amount, "receiver gets the full amount");
        assertEq(t.totalSupply(), 1_000_000_000e18);
    }

    function test_Burn() public {
        vm.prank(treasury);
        t.burn(1e18);
        assertEq(t.totalSupply(), 1_000_000_000e18 - 1e18);
    }

    function test_NoMintFunction() public {
        (bool ok,) = address(t).call(abi.encodeWithSignature("mint(address,uint256)", bob, 1));
        assertFalse(ok, "no mint");
        (ok,) = address(t).call(abi.encodeWithSignature("owner()"));
        assertFalse(ok, "no owner");
    }

    function test_Permit() public {
        (address owner, uint256 pk) = makeAddrAndKey("owner");
        vm.prank(treasury);
        t.transfer(owner, 100e18);
        uint256 deadline = block.timestamp + 1 hours;
        bytes32 structHash = keccak256(
            abi.encode(
                keccak256("Permit(address owner,address spender,uint256 value,uint256 nonce,uint256 deadline)"),
                owner, bob, 50e18, t.nonces(owner), deadline
            )
        );
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(pk, keccak256(abi.encodePacked("\x19\x01", t.DOMAIN_SEPARATOR(), structHash)));
        t.permit(owner, bob, 50e18, deadline, v, r, s);
        assertEq(t.allowance(owner, bob), 50e18);
    }

    function test_RevertZeroRecipient() public {
        vm.expectRevert("NoirToken: zero recipient");
        new NoirToken(address(0), 1);
    }
}
