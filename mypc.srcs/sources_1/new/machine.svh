/**
 * 機械語の型・定数と，機械語を作る関数
 */

`ifndef MACHINE_SVH
`define MACHINE_SVH

// 機械語の構成
//
//  31  29 28  23 22  19 18 13 12  7 6  1  0
// | type | func | mask | rs1 | rs2 | rd |imm| + イミディエイトデータ(32bit)

package machine_p;
    typedef logic [63:0] machine_t;   // 機械語のサイズ
    typedef logic [ 2:0] type_t;      // 命令タイプ
    typedef logic [ 5:0] func_t;      // 命令
    typedef logic [ 3:0] mask_t;      // マスクサイズ
    typedef logic [ 5:0] addr_t;      // レジスタのアドレスサイズ
    typedef logic [32:0] imm_t;       // イミディエイトデータのサイズ．最上位ビットはイミディエイトデータを使用するかのフラグ

    // 命令タイプ
    localparam type_t N_TYPE = 3'h0;  // 処理を実行しない
    localparam type_t P_TYPE = 3'h1;  // 演算系
    localparam type_t S_TYPE = 3'h2;  // シフト系
    localparam type_t A_TYPE = 3'h3;  // 代入系
    localparam type_t F_TYPE = 3'h4;  // 分岐系
    localparam type_t J_TYPE = 3'h5;  // ジャンプ系
    localparam type_t M_TYPE = 3'h6;  // メモリ系

    // 命令タイプの中の命令の種類(func)．番号は命令タイプごとに割り当てる

    // 処理を実行しない(N系)
    localparam func_t NOP = 6'h00;

    // 演算系(P系)
    localparam func_t AND  = 6'h00;
    localparam func_t OR   = 6'h01;
    localparam func_t XOR  = 6'h02;
    localparam func_t NOT  = 6'h03;
    localparam func_t NAND = 6'h04;
    localparam func_t ADD  = 6'h05;
    localparam func_t SUB  = 6'h06;
    localparam func_t MUL  = 6'h07;
    localparam func_t DIV  = 6'h08;
    localparam func_t DIVU = 6'h09;

    // シフト系(S系)
    localparam func_t SLL = 6'h00;
    localparam func_t SRL = 6'h01;
    localparam func_t SLA = 6'h02;
    localparam func_t SRA = 6'h03;

    // 代入系(A系)
    localparam func_t MOV = 6'h00;

    // 分岐系(F系)
    localparam func_t EQ   = 6'h00;
    localparam func_t NE   = 6'h01;
    localparam func_t LT   = 6'h02;
    localparam func_t GT   = 6'h03;
    localparam func_t ELT  = 6'h04;
    localparam func_t EGT  = 6'h05;
    localparam func_t LTU  = 6'h06;
    localparam func_t GTU  = 6'h07;
    localparam func_t ELTU = 6'h08;
    localparam func_t EGTU = 6'h09;

    // ジャンプ系(J系)
    localparam func_t JMP     = 6'h00;
    localparam func_t CALL    = 6'h01;
    localparam func_t RET     = 6'h02;
    localparam func_t SYSCALL = 6'h03;
    localparam func_t SYSRET  = 6'h04;

    // メモリ系(M系)
    localparam func_t RM  = 6'h00;
    localparam func_t WM  = 6'h01;
    localparam func_t BRM = 6'h02;
    localparam func_t BWM = 6'h03;
    localparam func_t RMR = 6'h04;
    localparam func_t WMR = 6'h05;

    // 処理を実行しない(N系)
    function machine_t nop(

    );
        nop = {N_TYPE, NOP, 4'h0, 6'h00, 6'h00, 6'h00, 33'h000000000};
    endfunction

    // 演算系(P系)
    function machine_t and_(
        input addr_t rs1,
        input addr_t rs2,
        input addr_t rd
    );
        and_ = {P_TYPE, AND, 4'h0, rs1, rs2, rd, 33'h000000000};
    endfunction
    function machine_t or_(
        input addr_t rs1,
        input addr_t rs2,
        input addr_t rd
    );
        or_ = {P_TYPE, OR, 4'h0, rs1, rs2, rd, 33'h000000000};
    endfunction
    function machine_t xor_(
        input addr_t rs1,
        input addr_t rs2,
        input addr_t rd
    );
        xor_ = {P_TYPE, XOR, 4'h0, rs1, rs2, rd, 33'h000000000};
    endfunction
    function machine_t not_(
        input addr_t rs1,
        input addr_t rd
    );
        not_ = {P_TYPE, NOT, 4'h0, rs1, 6'h00, rd, 33'h000000000};
    endfunction
    function machine_t nand_(
        input addr_t rs1,
        input addr_t rs2,
        input addr_t rd
    );
        nand_ = {P_TYPE, NAND, 4'h0, rs1, rs2, rd, 33'h000000000};
    endfunction
    function machine_t add(
        input addr_t rs1,
        input addr_t rs2,
        input addr_t rd
    );
        add = {P_TYPE, ADD, 4'h0, rs1, rs2, rd, 33'h000000000};
    endfunction
    function machine_t sub(
        input addr_t rs1,
        input addr_t rs2,
        input addr_t rd
    );
        sub = {P_TYPE, SUB, 4'h0, rs1, rs2, rd, 33'h000000000};
    endfunction
    function machine_t mul(
        input addr_t rs1,
        input addr_t rs2,
        input addr_t rd
    );
        mul = {P_TYPE, MUL, 4'h0, rs1, rs2, rd, 33'h000000000};
    endfunction
    function machine_t div(
        input addr_t rs1,
        input addr_t rs2,
        input addr_t rd,
        input imm_t imm
    );
        div = {P_TYPE, DIV, 4'h0, rs1, rs2, rd, imm};
    endfunction
    function machine_t divu(
        input addr_t rs1,
        input addr_t rs2,
        input addr_t rd,
        input imm_t imm
    );
        divu = {P_TYPE, DIVU, 4'h0, rs1, rs2, rd, imm};
    endfunction

    // シフト系(S系)
    function machine_t sll(
        input addr_t rs1,
        input addr_t rs2,
        input addr_t rd,
        input imm_t imm
    );
        sll = {S_TYPE, SLL, 4'h0, rs1, rs2, rd, imm};
    endfunction
    function machine_t srl(
        input addr_t rs1,
        input addr_t rs2,
        input addr_t rd,
        input imm_t imm
    );
        srl = {S_TYPE, SRL, 4'h0, rs1, rs2, rd, imm};
    endfunction
    function machine_t sla(
        input addr_t rs1,
        input addr_t rs2,
        input addr_t rd,
        input imm_t imm
    );
        sla = {S_TYPE, SLA, 4'h0, rs1, rs2, rd, imm};
    endfunction
    function machine_t sra(
        input addr_t rs1,
        input addr_t rs2,
        input addr_t rd,
        input imm_t imm
    );
        sra = {S_TYPE, SRA, 4'h0, rs1, rs2, rd, imm};
    endfunction

    // 代入系(A系)
    function machine_t mov(
        input mask_t mask,
        input addr_t rs1,
        input addr_t rd,
        input imm_t imm
    );
        mov = {A_TYPE, MOV, mask, rs1, 6'h00, rd, imm};
    endfunction

    // 分岐系(F系)
    function machine_t eq(
        input addr_t rs1,
        input addr_t rs2,
        input imm_t imm
    );
        eq = {F_TYPE, EQ, 4'h0, rs1, rs2, 6'h00, imm};
    endfunction
    function machine_t ne(
        input addr_t rs1,
        input addr_t rs2,
        input imm_t imm
    );
        ne = {F_TYPE, NE, 4'h0, rs1, rs2, 6'h00, imm};
    endfunction
    function machine_t lt(
        input addr_t rs1,
        input addr_t rs2,
        input imm_t imm
    );
        lt = {F_TYPE, LT, 4'h0, rs1, rs2, 6'h00, imm};
    endfunction
    function machine_t gt(
        input addr_t rs1,
        input addr_t rs2,
        input imm_t imm
    );
        gt = {F_TYPE, GT, 4'h0, rs1, rs2, 6'h00, imm};
    endfunction
    function machine_t elt(
        input addr_t rs1,
        input addr_t rs2,
        input imm_t imm
    );
        elt = {F_TYPE, ELT, 4'h0, rs1, rs2, 6'h00, imm};
    endfunction
    function machine_t egt(
        input addr_t rs1,
        input addr_t rs2,
        input imm_t imm
    );
        egt = {F_TYPE, EGT, 4'h0, rs1, rs2, 6'h00, imm};
    endfunction
    function machine_t ltu(
        input addr_t rs1,
        input addr_t rs2,
        input imm_t imm
    );
        ltu = {F_TYPE, LTU, 4'h0, rs1, rs2, 6'h00, imm};
    endfunction
    function machine_t gtu(
        input addr_t rs1,
        input addr_t rs2,
        input imm_t imm
    );
        gtu = {F_TYPE, GTU, 4'h0, rs1, rs2, 6'h00, imm};
    endfunction
    function machine_t eltu(
        input addr_t rs1,
        input addr_t rs2,
        input imm_t imm
    );
        eltu = {F_TYPE, ELTU, 4'h0, rs1, rs2, 6'h00, imm};
    endfunction
    function machine_t egtu(
        input addr_t rs1,
        input addr_t rs2,
        input imm_t imm
    );
        egtu = {F_TYPE, EGTU, 4'h0, rs1, rs2, 6'h00, imm};
    endfunction

    // ジャンプ系(J系)
    // ジャンプ(rs1かイミディエイトデータの値が示す番地へ飛ぶ)
    function machine_t jmp(
        input addr_t rs1,
        input imm_t imm
    );
        jmp = {J_TYPE, JMP, 4'h0, rs1, 6'h00, 6'h00, imm};
    endfunction

    // 関数呼び出し(戻り先をスタックに保存してジャンプ)
    function machine_t call(
        input addr_t rs1,
        input imm_t imm
    );
        call = {J_TYPE, CALL, 4'h0, rs1, 6'h00, 6'h00, imm};
    endfunction

    // 関数リターン(スタックから戻り先を復元してジャンプ．引数なし)
    function machine_t ret(

    );
        ret = {J_TYPE, RET, 4'h0, 6'h00, 6'h00, 6'h00, 33'h000000000};
    endfunction

    // システムコール(次の命令の番地を戻り先として保存し，カーネルモードでシステムコールハンドラへ飛ぶ．引数なし)
    function machine_t syscall(

    );
        syscall = {J_TYPE, SYSCALL, 4'h0, 6'h00, 6'h00, 6'h00, 33'h000000000};
    endfunction

    // カーネルモードからの復帰(保存した戻り先へ，ユーザーモードで飛ぶ．引数なし)
    function machine_t sysret(

    );
        sysret = {J_TYPE, SYSRET, 4'h0, 6'h00, 6'h00, 6'h00, 33'h000000000};
    endfunction

    // メモリ系(M系)
    function machine_t rm(
        input mask_t mask,
        input addr_t rs1,
        input addr_t rd,
        input imm_t imm
    );
        rm = {M_TYPE, RM, mask, rs1, 6'h00, rd, imm};
    endfunction
    function machine_t wm(
        input mask_t mask,
        input addr_t rs1,
        input addr_t rs2,
        input imm_t imm
    );
        wm = {M_TYPE, WM, mask, rs1, rs2, 6'h00, imm};
    endfunction
    function machine_t brm(
        input mask_t mask,
        input addr_t rs1,
        input addr_t rs2,
        input addr_t rd,
        input imm_t imm
    );
        brm = {M_TYPE, BRM, mask, rs1, rs2, rd, imm};
    endfunction
    function machine_t bwm(
        input mask_t mask,
        input addr_t rs1,
        input addr_t rs2,
        input addr_t rd,
        input imm_t imm
    );
        bwm = {M_TYPE, BWM, mask, rs1, rs2, rd, imm};
    endfunction
    function machine_t rmr(
        input mask_t mask,
        input addr_t rs1,
        input addr_t rd,
        input imm_t imm
    );
        rmr = {M_TYPE, RMR, mask, rs1, 6'h00, rd, imm};
    endfunction
    function machine_t wmr(
        input mask_t mask,
        input addr_t rs1,
        input addr_t rs2,
        input imm_t imm
    );
        wmr = {M_TYPE, WMR, mask, rs1, rs2, 6'h00, imm};
    endfunction

endpackage

`endif
