/**
 * ALUが命令を実行するための型・定数・関数
 */

`ifndef ALU_SVH
`define ALU_SVH

`include "machine.svh"
`include "ram.svh"
`include "util.svh"

package alu_p;
    import machine_p::*;

    // 列挙体
    typedef enum logic [2:0] {         // 例外の原因の番号．ユーザーモードで例外ハンドラへ飛ぶときに，例外の原因のレジスタへ書き込む
        EXCEPTION_NONE        = 3'd0,  // 例外ではなく，リセット直後の初期値(ユーザーモードでまだ例外が起きていない状態)を表す
        EXCEPTION_FETCH       = 3'd1,  // 命令をフェッチする番地が範囲外である
        EXCEPTION_ILLEGAL     = 3'd2,  // 不正な命令である
        EXCEPTION_PRIVILEGED  = 3'd3,  // カーネルモードでだけ許される操作を，ユーザーモードで行おうとした命令である
        EXCEPTION_DIVIDE_ZERO = 3'd4,  // 割り算の除数が0である
        EXCEPTION_MEMORY      = 3'd5   // メモリを読み書きする番地が範囲外である
    } exception_cause_enum;

    // 変数型
    typedef logic [31:0] register_t;   // レジスタサイズ

    // 定数
    localparam machine_p::addr_t REGISTER_MAX_ADDR = 6'h34;   // レジスタ番号の上限(0x00〜この値が有効)

    // 関数

    // レジスタ番号が指すレジスタを，カーネルモードで読み出せるかを返す
    // addr: レジスタ番号
    function util_p::bool_t is_readable(
        machine_p::addr_t addr
    );
        // レジスタ番号が指すレジスタの種類ごとに，カーネルモードで読み出せるかを決める
        unique case (addr) inside
            // 汎用レジスタ
            [6'h00:6'h0f]: is_readable = util_p::TRUE;
            // スタックポインタ
            6'h10:         is_readable = util_p::TRUE;
            // システムコールハンドラの番地
            6'h11:         is_readable = util_p::TRUE;
            // カーネルモードからの戻り先
            6'h12:         is_readable = util_p::TRUE;
            // ユーザーモードの領域の先頭の番地
            6'h13:         is_readable = util_p::TRUE;
            // ユーザーモードの領域の大きさ
            6'h14:         is_readable = util_p::TRUE;
            // 例外ハンドラの番地
            6'h15:         is_readable = util_p::TRUE;
            // 例外の原因
            6'h16:         is_readable = util_p::TRUE;
            // 割り込みハンドラの番地
            6'h17:         is_readable = util_p::TRUE;
            // 割り込み周期
            6'h18:         is_readable = util_p::TRUE;
            // タイマーが数えたサイクル数
            6'h19:         is_readable = util_p::TRUE;
            // 空き
            [6'h1a:6'h1b]: is_readable = util_p::FALSE;
            // フラグ
            6'h1c:         is_readable = util_p::TRUE;
            // RSI
            6'h1d:         is_readable = util_p::TRUE;
            // RAX
            6'h1e:         is_readable = util_p::TRUE;
            // プログラムカウンタ
            6'h1f:         is_readable = util_p::TRUE;
            // タクトスイッチ
            6'h20:         is_readable = util_p::TRUE;
            // DIPスイッチ
            6'h21:         is_readable = util_p::TRUE;
            // LED
            6'h22:         is_readable = util_p::FALSE;
            // RGB LED
            6'h23:         is_readable = util_p::FALSE;
            // Pmod A
            6'h24:         is_readable = util_p::FALSE;
            // Pmod B
            6'h25:         is_readable = util_p::FALSE;
            // AR8〜AR13
            6'h26:         is_readable = util_p::TRUE;
            // A(AREF)・AR_SDA・AR_SCL
            6'h27:         is_readable = util_p::FALSE;
            // AR0〜AR7
            6'h28:         is_readable = util_p::FALSE;
            // 空き
            6'h29:         is_readable = util_p::FALSE;
            // SPI
            6'h2a:         is_readable = util_p::TRUE;
            // 空き
            [6'h2b:6'h2c]: is_readable = util_p::FALSE;
            // GPIO
            [6'h2d:6'h30]: is_readable = util_p::FALSE;
            // UART
            6'h31:         is_readable = util_p::TRUE;
            // 空き
            [6'h32:6'h34]: is_readable = util_p::FALSE;
            // 定義されていない
            default:       is_readable = util_p::FALSE;
        endcase
    endfunction

    // レジスタ番号が指すレジスタへ，カーネルモードで書き込めるかを返す
    // addr: レジスタ番号
    function util_p::bool_t is_writable(
        machine_p::addr_t addr
    );
        // レジスタ番号が指すレジスタの種類ごとに，カーネルモードで書き込めるかを決める
        unique case (addr) inside
            // 汎用レジスタ
            [6'h00:6'h0f]: is_writable = util_p::TRUE;
            // スタックポインタ
            6'h10:         is_writable = util_p::TRUE;
            // システムコールハンドラの番地
            6'h11:         is_writable = util_p::TRUE;
            // カーネルモードからの戻り先
            6'h12:         is_writable = util_p::TRUE;
            // ユーザーモードの領域の先頭の番地
            6'h13:         is_writable = util_p::TRUE;
            // ユーザーモードの領域の大きさ
            6'h14:         is_writable = util_p::TRUE;
            // 例外ハンドラの番地
            6'h15:         is_writable = util_p::TRUE;
            // 例外の原因．例外ハンドラへ飛ぶときにだけ書き換わる
            6'h16:         is_writable = util_p::FALSE;
            // 割り込みハンドラの番地
            6'h17:         is_writable = util_p::TRUE;
            // 割り込み周期
            6'h18:         is_writable = util_p::TRUE;
            // タイマーが数えたサイクル数
            6'h19:         is_writable = util_p::TRUE;
            // 空き
            [6'h1a:6'h1b]: is_writable = util_p::FALSE;
            // フラグ
            6'h1c:         is_writable = util_p::FALSE;
            // RSI
            6'h1d:         is_writable = util_p::TRUE;
            // RAX
            6'h1e:         is_writable = util_p::TRUE;
            // プログラムカウンタ
            6'h1f:         is_writable = util_p::FALSE;
            // タクトスイッチ
            6'h20:         is_writable = util_p::FALSE;
            // DIPスイッチ
            6'h21:         is_writable = util_p::FALSE;
            // LED
            6'h22:         is_writable = util_p::TRUE;
            // RGB LED
            6'h23:         is_writable = util_p::TRUE;
            // Pmod A
            6'h24:         is_writable = util_p::TRUE;
            // Pmod B
            6'h25:         is_writable = util_p::TRUE;
            // AR8〜AR13
            6'h26:         is_writable = util_p::TRUE;
            // A(AREF)・AR_SDA・AR_SCL
            6'h27:         is_writable = util_p::TRUE;
            // AR0〜AR7
            6'h28:         is_writable = util_p::TRUE;
            // 空き
            6'h29:         is_writable = util_p::FALSE;
            // SPI
            6'h2a:         is_writable = util_p::TRUE;
            // 空き
            [6'h2b:6'h2c]: is_writable = util_p::FALSE;
            // GPIO
            [6'h2d:6'h30]: is_writable = util_p::TRUE;
            // UART
            6'h31:         is_writable = util_p::TRUE;
            // 空き
            [6'h32:6'h34]: is_writable = util_p::FALSE;
            // 定義されていない
            default:       is_writable = util_p::FALSE;
        endcase
    endfunction

    // レジスタ番号が指すレジスタで使うビット(レジスタ配列が値を保持するビット)を1にした値を返す
    // addr: レジスタ番号
    function register_t used_bits(
        machine_p::addr_t addr
    );
        // レジスタ番号が指すレジスタの種類ごとに，使うビットを決める
        unique case (addr) inside
            // 汎用レジスタ
            [6'h00:6'h0f]: used_bits = '1;
            // スタックポインタ
            6'h10:         used_bits = '1;
            // システムコールハンドラの番地
            6'h11:         used_bits = '1;
            // カーネルモードからの戻り先
            6'h12:         used_bits = '1;
            // ユーザーモードの領域の先頭の番地．メモリの番地を表せる幅のビットのうち，下位3ビットを除いたもの．
            // 8の倍数に揃えるのは，領域の先頭から8の倍数だけ離れた位置に置く命令(8バイト)を，メインメモリでも8の倍数の番地に置くため
            6'h13:         used_bits = register_t'(ram_p::RAM_SIZE - 1) & ~register_t'(7);
            // ユーザーモードの領域の大きさ．メモリの容量(メモリ全体を領域にする場合の大きさ)を表せる幅のビットのうち，下位3ビットを除いたもの．この幅は容量を超える値も表せるため，容量を超える値も持つ．
            // 8の倍数に揃えるのは，領域の末尾に命令の一部だけが入る形にしないため
            6'h14:         used_bits = register_t'(ram_p::RAM_SIZE * 2 - 1) & ~register_t'(7);
            // 例外ハンドラの番地
            6'h15:         used_bits = '1;
            // 例外の原因．原因の番号を表せる幅のビット
            6'h16:         used_bits = register_t'(2 ** $bits(exception_cause_enum) - 1);
            // 割り込みハンドラの番地
            6'h17:         used_bits = '1;
            // 割り込み周期
            6'h18:         used_bits = '1;
            // タイマーが数えたサイクル数
            6'h19:         used_bits = '1;
            // 空き
            [6'h1a:6'h1b]: used_bits = '0;
            // フラグ．値を格納する命令がない
            6'h1c:         used_bits = '0;
            // RSI
            6'h1d:         used_bits = '1;
            // RAX
            6'h1e:         used_bits = '1;
            // プログラムカウンタ．値はレジスタ配列ではなく命令の番地として別に持つ
            6'h1f:         used_bits = '0;
            // タクトスイッチ
            6'h20:         used_bits = 32'hf;
            // DIPスイッチ
            6'h21:         used_bits = 32'h3;
            // LED
            6'h22:         used_bits = 32'hf;
            // RGB LED
            6'h23:         used_bits = 32'h3f;
            // Pmod A
            6'h24:         used_bits = 32'hff;
            // Pmod B
            6'h25:         used_bits = 32'hff;
            // AR8〜AR13
            6'h26:         used_bits = 32'h3f;
            // A(AREF)・AR_SDA・AR_SCL
            6'h27:         used_bits = 32'h7;
            // AR0〜AR7
            6'h28:         used_bits = 32'hff;
            // 空き
            6'h29:         used_bits = '0;
            // SPI
            6'h2a:         used_bits = 32'hf;
            // 空き
            [6'h2b:6'h2c]: used_bits = '0;
            // GPIO0〜GPIO7．どのピンにも出力しない
            6'h2d:         used_bits = '0;
            // GPIO8〜GPIO15
            6'h2e:         used_bits = 32'hff;
            // GPIO16〜GPIO23
            6'h2f:         used_bits = 32'hff;
            // GPIO24〜GPIO26
            6'h30:         used_bits = 32'h7;
            // UART．使うビットは，値を保持する，橋渡し回路の状態を写すビット(16〜25ビット目)である
            // 書き込む値のビット(0〜9ビット目)は，指示や通知として橋渡し回路へ伝わり，値を保持せず常に0として読む
            6'h31:         used_bits = 32'h03ff_0000;
            // 空き
            [6'h32:6'h34]: used_bits = '0;
            // 定義されていない
            default:       used_bits = '0;
        endcase
    endfunction

    // レジスタ番号が指すレジスタが，読み書きの両方ができ，書き込んだ値の一部のビットだけが反映されるレジスタかを返す
    // addr: レジスタ番号
    function util_p::bool_t is_partially_reflected(
        machine_p::addr_t addr
    );
        is_partially_reflected =
            // 読み出せる
            is_readable(addr)
            // かつ，書き込める
            && is_writable(addr)
            // かつ，使わないビットを持つ
            && used_bits(addr) != '1;
    endfunction

    // レジスタ番号が，ユーザーモードで読み書きを禁じるレジスタ番号かを返す
    // addr: レジスタ番号
    function util_p::bool_t is_kernel_only(
        machine_p::addr_t addr
    );
        is_kernel_only =
            // システムコールハンドラの番地と，カーネルモードからの戻り先(ユーザーモードのプログラムに，カーネルモードへの入口と戻り先を変えさせない)
            addr inside {6'h11, 6'h12}
            // または，ユーザーモードの領域の先頭の番地と大きさ(ユーザーモードのプログラムに，領域を変えさせない)
            || addr inside {6'h13, 6'h14}
            // または，例外ハンドラの番地と例外の原因(ユーザーモードのプログラムに，OSが扱う例外の飛び先と原因を読み書きさせない)
            || addr inside {6'h15, 6'h16}
            // または，割り込みハンドラの番地(ユーザーモードのプログラムに，割り込みの飛び先を変えさせない)
            || addr == 6'h17
            // または，割り込み周期(ユーザーモードのプログラムに，割り込みを止めさせない)
            || addr == 6'h18
            // または，タイマーが数えたサイクル数(ユーザーモードのプログラムに，次の割り込みまでの時間を変えさせない)
            || addr == 6'h19
            // または，周辺機器のレジスタ以降のレジスタ番号(OSが状態を持つため，ユーザーモードのプログラムに書き換えさせない)
            || addr >= 6'h20;
    endfunction

    // レジスタ番号が指すレジスタを，指定した動作状態で読み出せるかを返す
    // kernel_mode: カーネルモードか(0ならユーザーモード)
    // addr: レジスタ番号
    function util_p::bool_t is_readable_in_mode(
        logic             kernel_mode,
        machine_p::addr_t addr
    );
        is_readable_in_mode =
            // カーネルモードで読み出せる
            is_readable(addr)
            // かつ，カーネルモードである
            && (kernel_mode
                // または，ユーザーモードで読み書きを禁じるレジスタ番号ではない
                || !is_kernel_only(addr));
    endfunction

    // レジスタ番号が指すレジスタへ，指定した動作状態で書き込めるかを返す
    // kernel_mode: カーネルモードか(0ならユーザーモード)
    // addr: レジスタ番号
    function util_p::bool_t is_writable_in_mode(
        logic             kernel_mode,
        machine_p::addr_t addr
    );
        is_writable_in_mode =
            // カーネルモードで書き込める
            is_writable(addr)
            // かつ，カーネルモードである
            && (kernel_mode
                // または，ユーザーモードで読み書きを禁じるレジスタ番号ではない
                || !is_kernel_only(addr));
    endfunction

    // デコードした命令を，指定した動作状態で実行できるかを返す
    // kernel_mode: 命令を実行する動作状態がカーネルモードか(0ならユーザーモード)
    // pc_valid: 命令を，命令を置ける番地からフェッチできたか
    // m_type, func, rs1, rs2, rd, imm: デコードした命令の各フィールド
    // 戻り値: 実行できれば真．実行時に確かめる例外(割り算の除数が0，メモリを読み書きする番地が範囲外など)は判定しない
    function util_p::bool_t is_instruction_executable(
        logic             kernel_mode,
        logic             pc_valid,
        machine_p::type_t m_type,
        machine_p::func_t func,
        machine_p::addr_t rs1,
        machine_p::addr_t rs2,
        machine_p::addr_t rd,
        machine_p::imm_t  imm
    );
        // 命令のフェッチ元，レジスタ番号の範囲，命令の種類の順に，実行できるかを判定する
        if (!pc_valid) begin
            // 範囲外からフェッチした命令は，中身がNOPであっても実行できないものとする
            is_instruction_executable = util_p::FALSE;
        end else if (
            // rs1がレジスタ番号の上限を超える
            rs1 > REGISTER_MAX_ADDR
            // または，rs2がレジスタ番号の上限を超える
            || rs2 > REGISTER_MAX_ADDR
            // または，rdがレジスタ番号の上限を超える
            || rd > REGISTER_MAX_ADDR
        ) begin
            // rs1・rs2・rdは命令の種類によらず機械語中に必ず存在するフィールドのため，命令が
            // 実際には使わないレジスタ番号であっても，レジスタ番号の上限を超えていれば無条件に
            // 実行できないものとする(範囲外のレジスタ番号のレジスタを読み出さないようにするため)
            // immがレジスタ番号を表すのは割り算の余りの書き込み先だけのため，immのレジスタ番号の範囲は割り算の判定で確かめる
            is_instruction_executable = util_p::FALSE;
        end else begin
            // 命令タイプとfuncごとに，命令を実行できるかを判定する
            unique case (m_type)
                // 処理を実行しないだけなので，funcがNOPであれば常に実行できる
                N_TYPE: begin
                    is_instruction_executable = (func == NOP);
                end
                P_TYPE: begin
                    unique case (func)
                        // 単項演算: 読み出し元1つから読み出せ，書き込み先へ書き込めるか
                        NOT:
                            is_instruction_executable = is_readable_in_mode(kernel_mode, rs1) && is_writable_in_mode(kernel_mode, rd);
                        // 二項演算: 読み出し元2つから読み出せ，書き込み先へ書き込めるか
                        AND, OR, XOR, NAND, ADD, SUB, MUL:
                            is_instruction_executable =
                                // rs1が指す読み出し元から読み出せる
                                is_readable_in_mode(kernel_mode, rs1)
                                // かつ，rs2が指す読み出し元から読み出せる
                                && is_readable_in_mode(kernel_mode, rs2)
                                // かつ，rdが指す書き込み先へ書き込める
                                && is_writable_in_mode(kernel_mode, rd);
                        // 割り算: 読み出し元2つから読み出せ，書き込み先(イミディエイトデータ使用時は余りの書き込み先も)へ書き込めるか
                        DIV, DIVU:
                            is_instruction_executable =
                                // rs1が指す読み出し元から読み出せる
                                is_readable_in_mode(kernel_mode, rs1)
                                // かつ，rs2が指す読み出し元から読み出せる
                                && is_readable_in_mode(kernel_mode, rs2)
                                // かつ，rdが指す書き込み先へ書き込める
                                && is_writable_in_mode(kernel_mode, rd)
                                // かつ，イミディエイトデータを使わない(余りを書き込まないため，余りの書き込み先を判定しない)
                                && (!imm[32]
                                    // または，余りの書き込み先のレジスタ番号が，イミディエイトデータ全体で上限以下である
                                    // (下位6ビットだけで判定すると，上限を超えるレジスタ番号が下位6ビットで折り返したレジスタ番号として通るため)
                                    || (imm[31:0] <= REGISTER_MAX_ADDR
                                        // かつ，そのレジスタ番号のレジスタへ書き込める(上限以下のため下位6ビットで表せる)
                                        && is_writable_in_mode(kernel_mode, imm[5:0])));
                        // それ以外は不正な命令として実行できないものとする
                        default: is_instruction_executable = util_p::FALSE;
                    endcase
                end
                S_TYPE: begin
                    unique case (func)
                        // シフト系: 1つ目の読み出し元から読み出せ，イミディエイトデータ未使用時は2つ目の読み出し元からも読み出せ，書き込み先へ書き込めるか
                        SLL, SRL, SLA, SRA:
                            is_instruction_executable =
                                // rs1が指す読み出し元から読み出せる
                                is_readable_in_mode(kernel_mode, rs1)
                                // かつ，イミディエイトデータを使う(シフト量にrs2を使わない)
                                && (imm[32]
                                    // または，rs2が指す読み出し元から読み出せる
                                    || is_readable_in_mode(kernel_mode, rs2))
                                // かつ，rdが指す書き込み先へ書き込める
                                && is_writable_in_mode(kernel_mode, rd);
                        // それ以外は不正な命令として実行できないものとする
                        default: is_instruction_executable = util_p::FALSE;
                    endcase
                end
                A_TYPE: begin
                    unique case (func)
                        // 代入系: 書き込み先へ書き込め，イミディエイトデータ未使用時は読み出し元からも読み出せるか
                        MOV:
                            is_instruction_executable =
                                // rdが指す書き込み先へ書き込める
                                is_writable_in_mode(kernel_mode, rd)
                                // かつ，イミディエイトデータを使う(代入する値にrs1を使わない)
                                && (imm[32]
                                    // または，rs1が指す読み出し元から読み出せる
                                    || is_readable_in_mode(kernel_mode, rs1));
                        // それ以外は不正な命令として実行できないものとする
                        default: is_instruction_executable = util_p::FALSE;
                    endcase
                end
                F_TYPE: begin
                    unique case (func)
                        // 分岐系: 読み出し元2つから読み出せ，かつ分岐先をイミディエイトデータで指定しているか
                        EQ, NE, LT, GT, ELT, EGT, LTU, GTU, ELTU, EGTU:
                            is_instruction_executable =
                                // rs1が指す読み出し元から読み出せる
                                is_readable_in_mode(kernel_mode, rs1)
                                // かつ，rs2が指す読み出し元から読み出せる
                                && is_readable_in_mode(kernel_mode, rs2)
                                // かつ，分岐先をイミディエイトデータで指定している
                                && imm[32];
                        // それ以外は不正な命令として実行できないものとする
                        default: is_instruction_executable = util_p::FALSE;
                    endcase
                end
                J_TYPE: begin
                    unique case (func)
                        // ジャンプ・関数呼び出し: ジャンプ先をイミディエイトデータで指定しているか，読み出し元から読み出せるか
                        JMP, CALL: is_instruction_executable = imm[32] || is_readable_in_mode(kernel_mode, rs1);
                        // 関数リターンは引数を使わないので，デコード時点では常に実行できる(戻り先を読み出すスタックの番地は実行時に判定する)
                        RET:       is_instruction_executable = util_p::TRUE;
                        // システムコールは引数を使わず，どちらの動作状態でも実行できる
                        SYSCALL:   is_instruction_executable = util_p::TRUE;
                        // カーネルモードからの復帰は引数を使わず，カーネルモードでだけ実行できる
                        SYSRET:    is_instruction_executable = kernel_mode;
                        // それ以外は不正な命令として実行できないものとする
                        default:   is_instruction_executable = util_p::FALSE;
                    endcase
                end
                M_TYPE: begin
                    unique case (func)
                        // メモリ読み込み: 書き込み先へ書き込め，かつ読み込む番地をイミディエイトデータで
                        // 指定しているか読み出し元から読み出せるか
                        RM:
                            is_instruction_executable =
                                // rdが指す書き込み先へ書き込める
                                is_writable_in_mode(kernel_mode, rd)
                                // かつ，読み込む番地をイミディエイトデータで指定している
                                && (imm[32]
                                    // または，rs1が指す，読み込む番地の読み出し元から読み出せる
                                    || is_readable_in_mode(kernel_mode, rs1));
                        // メモリ書き込み: 書き込むデータの読み出し元から読み出せ，かつ書き込む番地を
                        // イミディエイトデータで指定しているか読み出し元から読み出せるか
                        WM:
                            is_instruction_executable =
                                // rs2が指す，書き込むデータの読み出し元から読み出せる
                                is_readable_in_mode(kernel_mode, rs2)
                                // かつ，書き込む番地をイミディエイトデータで指定している
                                && (imm[32]
                                    // または，rs1が指す，書き込む番地の読み出し元から読み出せる
                                    || is_readable_in_mode(kernel_mode, rs1));
                        // レジスタ相対のメモリ読み込み: 番地の基準になる読み出し元から読み出せ，書き込み先へ書き込め，
                        // かつ番地に足すイミディエイトデータを指定しているか
                        RMR:
                            is_instruction_executable =
                                // rs1が指す，番地の基準になる読み出し元から読み出せる
                                is_readable_in_mode(kernel_mode, rs1)
                                // かつ，rdが指す書き込み先へ書き込める
                                && is_writable_in_mode(kernel_mode, rd)
                                // かつ，番地に足すイミディエイトデータを指定している
                                && imm[32];
                        // レジスタ相対のメモリ書き込み: 番地の基準になる読み出し元と，書き込むデータの読み出し元から読み出せ，
                        // かつ番地に足すイミディエイトデータを指定しているか
                        WMR:
                            is_instruction_executable =
                                // rs1が指す，番地の基準になる読み出し元から読み出せる
                                is_readable_in_mode(kernel_mode, rs1)
                                // かつ，rs2が指す，書き込むデータの読み出し元から読み出せる
                                && is_readable_in_mode(kernel_mode, rs2)
                                // かつ，番地に足すイミディエイトデータを指定している
                                && imm[32];
                        // それ以外は不正な命令として実行できないものとする
                        default: is_instruction_executable = util_p::FALSE;
                    endcase
                end
                // 定義されていない命令タイプは実行できないものとする
                default: begin
                    is_instruction_executable = util_p::FALSE;
                end
            endcase
        end
    endfunction
endpackage

`endif
