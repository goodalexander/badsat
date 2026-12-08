// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title A minimal ERC-20 that only its creating market can mint and burn.
contract SeriesToken {
    error NotMarket();
    error Insufficient();

    string public name;
    string public symbol;
    uint8 public constant decimals = 6;
    address public immutable market;
    uint256 public totalSupply;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    event Transfer(address indexed from, address indexed to, uint256 value);
    event Approval(address indexed owner, address indexed spender, uint256 value);

    constructor(string memory name_, string memory symbol_) {
        name = name_;
        symbol = symbol_;
        market = msg.sender;
    }

    function transfer(address to, uint256 v) external returns (bool) {
        _move(msg.sender, to, v);
        return true;
    }

    function approve(address s, uint256 v) external returns (bool) {
        allowance[msg.sender][s] = v;
        emit Approval(msg.sender, s, v);
        return true;
    }

    function transferFrom(address f, address to, uint256 v) external returns (bool) {
        uint256 a = allowance[f][msg.sender];
        if (a != type(uint256).max) {
            if (a < v) revert Insufficient();
            allowance[f][msg.sender] = a - v;
        }
        _move(f, to, v);
        return true;
    }

    function mint(address to, uint256 v) external {
        if (msg.sender != market) revert NotMarket();
        totalSupply += v;
        balanceOf[to] += v;
        emit Transfer(address(0), to, v);
    }

    function burn(address from, uint256 v) external {
        if (msg.sender != market) revert NotMarket();
        if (balanceOf[from] < v) revert Insufficient();
        balanceOf[from] -= v;
        totalSupply -= v;
        emit Transfer(from, address(0), v);
    }

    function _move(address f, address to, uint256 v) private {
        if (balanceOf[f] < v) revert Insufficient();
        balanceOf[f] -= v;
        balanceOf[to] += v;
        emit Transfer(f, to, v);
    }
}
