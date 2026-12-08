// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

contract MockERC20 {
    string public name; uint8 public constant decimals = 6;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;
    uint256 public totalSupply;
    constructor(string memory n) { name = n; }
    function mint(address to, uint256 v) public { balanceOf[to] += v; totalSupply += v; }
    function burn(address f, uint256 v) public { balanceOf[f] -= v; totalSupply -= v; }
    function approve(address s, uint256 v) external returns (bool) { allowance[msg.sender][s] = v; return true; }
    function transfer(address to, uint256 v) external returns (bool) { balanceOf[msg.sender] -= v; balanceOf[to] += v; return true; }
    function transferFrom(address f, address to, uint256 v) external returns (bool) {
        if (allowance[f][msg.sender] != type(uint256).max) allowance[f][msg.sender] -= v;
        balanceOf[f] -= v; balanceOf[to] += v; return true;
    }
}

/// aToken: balances grow when the test calls `earn`. Liquidity is the USDC it holds.
contract MockAToken is MockERC20 {
    address public pool;
    constructor() MockERC20("aUSDC") { pool = msg.sender; }
    function poolMint(address to, uint256 v) external { require(msg.sender == pool); mint(to, v); }
    function poolBurn(address f, uint256 v) external { require(msg.sender == pool); burn(f, v); }
    function send(MockERC20 u, address to, uint256 v) external { require(msg.sender == pool); u.transfer(to, v); }
}

contract MockPool {
    MockERC20 public usdc; MockAToken public aToken;
    constructor(MockERC20 u) { usdc = u; aToken = new MockAToken(); }
    function supply(address, uint256 amount, address onBehalfOf, uint16) external {
        usdc.transferFrom(msg.sender, address(aToken), amount);
        aToken.poolMint(onBehalfOf, amount);
    }
    function withdraw(address, uint256 amount, address to) external returns (uint256) {
        if (amount == type(uint256).max) amount = aToken.balanceOf(msg.sender);
        aToken.poolBurn(msg.sender, amount);
        aToken.send(usdc, to, amount);
        return amount;
    }
    /// interest: credit `who` with `v` aTokens, backed by new USDC liquidity
    function earn(address who, uint256 v) external { aToken.poolMint(who, v); usdc.mint(address(aToken), v); }
    /// a loss: burn aTokens from `who`
    function lose(address who, uint256 v) external { aToken.poolBurn(who, v); }
    /// borrowers take liquidity out
    function drain(uint256 v) external { aToken.send(usdc, address(0xdead), v); }
}
