/**
 * ROMから命令を読み出すための型・定数・インターフェース
 */

`ifndef ROM_SVH
`define ROM_SVH

`include "machine.svh"

package rom_p;
    localparam int MAX_LINE_NUM = 16384;       // アセンブラが許容する最大命令数(アセンブラ(pyntaxis)がROMに置ける命令数の上限と一致させる)
    typedef logic [$clog2(MAX_LINE_NUM)-1:0] pc_bus_t;  // プログラムカウンタ
endpackage

// インターフェース定義
interface rom_read_if;  // ROM読み出しインターフェース
    rom_p::pc_bus_t      pc;
    machine_p::machine_t machine;
    logic                valid;  // pcがROMの命令数に収まっているか

    modport slave(
        input pc,
        output machine,
        output valid
    );

    modport master(
        output pc,
        input machine,
        input valid
    );
endinterface

`endif
