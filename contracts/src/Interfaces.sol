// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

interface IERC20 {
    function balanceOf(address) external view returns (uint256);
    function transfer(address, uint256) external returns (bool);
    function transferFrom(address, address, uint256) external returns (bool);
    function approve(address, uint256) external returns (bool);
}

/// @notice The subset of Aave v3's Pool used here.
interface IAavePool {
    function supply(address asset, uint256 amount, address onBehalfOf, uint16 referralCode) external;
    function withdraw(address asset, uint256 amount, address to) external returns (uint256);
}

/// @notice The subset of the Bitcoin relay used by the market.
interface IBtcRelay {
    function best() external view returns (uint256);
    function lastSwitch() external view returns (uint256);
    function bestHeight() external view returns (uint256);
    function isUnder(uint256 r, uint256 height, uint256 tip) external view returns (bool);
    function headerInRun(uint256 r, uint256 height, bytes memory header, bytes32[] memory branch)
        external
        view
        returns (bytes32);
    function runSummary(uint256 r)
        external
        view
        returns (uint32 startHeight, uint32 endHeight, uint32 endTime, address relayer);
}
