// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;
import {HeaderStore} from "../src/HeaderStore.sol";
library CP {
    function mainnet30240() internal pure returns (HeaderStore.Ctx memory c) {
        uint32[11] memory t = [uint32(1261122194), 1261122541, 1261123052, 1261124064, 1261124583, 1261124749, 1261125413, 1261127280, 1261127635, 1261128623, 1261130161];
        c = HeaderStore.Ctx(0xa8b07f5c33035eb3b1dcbe5f2c77f1c7b274b856f932ddf0a0bfa80f00000000, 30240, 486604799, 1261130161, 0, t);
    }
    uint256 constant MAIN_TIP_TIME = 1263250117;
    uint32 constant BITS_32256 = 486594666;
    function regtest0() internal pure returns (HeaderStore.Ctx memory c) {
        uint32[11] memory t = [uint32(1699999990), 1699999991, 1699999992, 1699999993, 1699999994, 1699999995, 1699999996, 1699999997, 1699999998, 1699999999, 1700000000];
        c = HeaderStore.Ctx(0x8f8696655a1f1fca72c867047ffe042f84c8fc8c53ff25a87a546244d2af9171, 0, 545259519, 1700000000, 0, t);
    }
    bytes constant REG_COINBASE = hex"73796e74686574696320636f696e6261736520666f722074657374732c206e6f74203634206279746573206c6f6e672e2e2e2e2e2e";
}
