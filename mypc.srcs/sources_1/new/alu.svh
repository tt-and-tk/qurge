/**
 * aluに関する関数など
 */

`ifndef ALU_SVH
`define ALU_SVH

`include "util.svh"
`include "decoder.svh"
`include "ram.svh"

package alu_p;
    import machine_p::*;

    // 列挙体
    typedef enum type_t {   // 機械語の命令タイプ
        N_TYPE,   // 処理を実行しない
        P_TYPE,   // 演算系
        S_TYPE,   // シフト系
        A_TYPE,   // 代入系
        F_TYPE,   // 分岐系
        J_TYPE,   // ジャンプ系
        M_TYPE    // メモリ系
    } type_enum;

    // 変数型
    typedef logic [31:0] register_t;   // レジスタサイズ

    // 例外の原因の番号．ユーザーモードで例外ハンドラへ飛ぶときに，例外の原因のレジスタへ書き込む
    typedef enum logic [2:0] {
        EXCEPTION_NONE        = 3'd0,  // 例外ではなく，リセット直後の初期値(ユーザーモードでまだ例外が起きていない状態)を表す
        EXCEPTION_FETCH       = 3'd1,  // 命令を取り出す番地が範囲外である
        EXCEPTION_ILLEGAL     = 3'd2,  // 不正な命令である
        EXCEPTION_PRIVILEGED  = 3'd3,  // カーネルモードでだけ許される操作を，ユーザーモードで行おうとした命令である
        EXCEPTION_DIVIDE_ZERO = 3'd4,  // 割り算の除数が0である
        EXCEPTION_MEMORY      = 3'd5   // メモリを読み書きする番地が範囲外である
    } exception_cause_enum;

    // 定数
    localparam machine_p::addr_t REGISTER_MAX_ADDR = 6'h34;   // レジスタ配列の最大有効番地(0x00〜この値が有効)

    // 関数
    function util_p::bool_t is_readable(   // そのアドレスのレジスタが，カーネルモードで読み込み可能か
        machine_p::addr_t addr
    );
        // CPU内のレジスタ
        if (6'h00 <= addr && addr <= 6'h0f)
            is_readable = util_p::TRUE;
        // スタックポインタ
        else if (addr == 6'h10)
            is_readable = util_p::TRUE;
        // システムコールハンドラの番地
        else if (addr == 6'h11)
            is_readable = util_p::TRUE;
        // カーネルモードからの戻り先
        else if (addr == 6'h12)
            is_readable = util_p::TRUE;
        // ユーザーモードの領域の先頭の番地
        else if (addr == 6'h13)
            is_readable = util_p::TRUE;
        // ユーザーモードの領域の大きさ
        else if (addr == 6'h14)
            is_readable = util_p::TRUE;
        // 例外ハンドラの番地
        else if (addr == 6'h15)
            is_readable = util_p::TRUE;
        // 例外の原因
        else if (addr == 6'h16)
            is_readable = util_p::TRUE;
        // 割り込みハンドラの番地
        else if (addr == 6'h17) begin
            is_readable = util_p::TRUE;
        end
        // 割り込み周期
        else if (addr == 6'h18) begin
            is_readable = util_p::TRUE;
        end
        // タイマーが数えたサイクル数
        else if (addr == 6'h19) begin
            is_readable = util_p::TRUE;
        end
        // 空き
        else if (6'h1a <= addr && addr <= 6'h1b) begin
            is_readable = util_p::FALSE;
        end
        // フラグ
        else if (addr == 6'h1c)
            is_readable = util_p::TRUE;
        // 引数が格納されているレジスタの一つ目の番地
        else if (addr == 6'h1d)
            is_readable = util_p::TRUE;
        // 演算結果
        else if (addr == 6'h1e)
            is_readable = util_p::TRUE;
        // プログラムカウンタ
        else if (addr == 6'h1f)
            is_readable = util_p::TRUE;
        // タクトスイッチ
        else if (addr == 6'h20)
            is_readable = util_p::TRUE;
        // DIPスイッチ
        else if (addr == 6'h21)
            is_readable = util_p::TRUE;
        // LED
        else if (addr == 6'h22)
            is_readable = util_p::FALSE;
        // RGB LED
        else if (addr == 6'h23)
            is_readable = util_p::FALSE;
        // Pmod A
        else if (addr == 6'h24)
            is_readable = util_p::FALSE;
        // Pmod B
        else if (addr == 6'h25)
            is_readable = util_p::FALSE;
        // AR8〜AR13
        else if (addr == 6'h26)
            is_readable = util_p::TRUE;
        // AR0〜AR7
        else if (addr == 6'h28)
            is_readable = util_p::FALSE;
        // I2C
        else if (addr == 6'h27)
            is_readable = util_p::FALSE;
        // 空き
        else if (addr == 6'h29)
            is_readable = util_p::FALSE;
        // SPI
        else if (addr == 6'h2a)
            is_readable = util_p::TRUE;
        // アナログピン
        else if (addr == 6'h2b)
            is_readable = util_p::FALSE;    // オミット
        // XADC
        else if (addr == 6'h2c)
            is_readable = util_p::FALSE;    // オミット
        // GPIO
        else if (6'h2d <= addr && addr <= 6'h30)
            is_readable = util_p::FALSE;
        // UART
        else if (addr == 6'h31)
            is_readable = util_p::TRUE;
        // 空き
        else if (6'h32 <= addr && addr <= 6'h34)
            is_readable = util_p::FALSE;
        // 定義されていない
        else
            is_readable = util_p::FALSE;
    endfunction
    function util_p::bool_t is_writable(  // そのアドレスのレジスタが，カーネルモードで書き込み可能か
        machine_p::addr_t addr
    );
        // CPU内のレジスタ
        if (6'h00 <= addr && addr <= 6'h0f)
            is_writable = util_p::TRUE;
        // スタックポインタ
        else if (addr == 6'h10)
            is_writable = util_p::TRUE;
        // システムコールハンドラの番地
        else if (addr == 6'h11)
            is_writable = util_p::TRUE;
        // カーネルモードからの戻り先
        else if (addr == 6'h12)
            is_writable = util_p::TRUE;
        // ユーザーモードの領域の先頭の番地
        else if (addr == 6'h13)
            is_writable = util_p::TRUE;
        // ユーザーモードの領域の大きさ
        else if (addr == 6'h14)
            is_writable = util_p::TRUE;
        // 例外ハンドラの番地
        else if (addr == 6'h15)
            is_writable = util_p::TRUE;
        // 例外の原因．例外ハンドラへ飛ぶときにだけ書き換わる
        else if (addr == 6'h16)
            is_writable = util_p::FALSE;
        // 割り込みハンドラの番地
        else if (addr == 6'h17) begin
            is_writable = util_p::TRUE;
        end
        // 割り込み周期
        else if (addr == 6'h18) begin
            is_writable = util_p::TRUE;
        end
        // タイマーが数えたサイクル数
        else if (addr == 6'h19) begin
            is_writable = util_p::TRUE;
        end
        // 空き
        else if (6'h1a <= addr && addr <= 6'h1b) begin
            is_writable = util_p::FALSE;
        end
        // フラグ
        else if (addr == 6'h1c)
            is_writable = util_p::FALSE;
        // 引数が格納されているレジスタの一つ目の番地
        else if (addr == 6'h1d)
            is_writable = util_p::TRUE;
        // 演算結果
        else if (addr == 6'h1e)
            is_writable = util_p::TRUE;
        // プログラムカウンタ
        else if (addr == 6'h1f)
            is_writable = util_p::FALSE;
        // タクトスイッチ
        else if (addr == 6'h20)
            is_writable = util_p::FALSE;
        // DIPスイッチ
        else if (addr == 6'h21)
            is_writable = util_p::FALSE;
        // LED
        else if (addr == 6'h22)
            is_writable = util_p::TRUE;
        // RGB LED
        else if (addr == 6'h23)
            is_writable = util_p::TRUE;
        // Pmod A
        else if (addr == 6'h24)
            is_writable = util_p::TRUE;
        // Pmod B
        else if (addr == 6'h25)
            is_writable = util_p::TRUE;
        // AR8〜AR13
        else if (addr == 6'h26)
            is_writable = util_p::TRUE;
        // AR0〜AR7
        else if (addr == 6'h28)
            is_writable = util_p::TRUE;
        // I2C
        else if (addr == 6'h27)
            is_writable = util_p::TRUE;
        // 空き
        else if (addr == 6'h29)
            is_writable = util_p::FALSE;
        // SPI
        else if (addr == 6'h2a)
            is_writable = util_p::TRUE;
        // アナログピン
        else if (addr == 6'h2b)
            is_writable = util_p::FALSE;    // オミット
        // XADC
        else if (addr == 6'h2c)
            is_writable = util_p::FALSE;    // オミット
        // GPIO
        else if (6'h2d <= addr && addr <= 6'h30)
            is_writable = util_p::TRUE;
        // UART
        else if (addr == 6'h31)
            is_writable = util_p::TRUE;
        // 空き
        else if (6'h32 <= addr && addr <= 6'h34)
            is_writable = util_p::FALSE;
        // 定義されていない
        else
            is_writable = util_p::FALSE;
    endfunction
    function register_t used_bits(  // そのアドレスのレジスタで使うビットを1で表した値．使わないビットは常に0になる
        machine_p::addr_t addr
    );
        // CPU内のレジスタ
        if (6'h00 <= addr && addr <= 6'h0f)
            used_bits = '1;
        // スタックポインタ
        else if (addr == 6'h10)
            used_bits = '1;
        // システムコールハンドラの番地
        else if (addr == 6'h11)
            used_bits = '1;
        // カーネルモードからの戻り先
        else if (addr == 6'h12)
            used_bits = '1;
        // ユーザーモードの領域の先頭の番地．メモリの番地を表せるビットのうち，下位3ビットを除いたもの．
        // 8の倍数に揃えるのは，領域の先頭から8の倍数だけ離れた位置に置く命令(8バイト)を，メインメモリでも8の倍数の番地に置くため
        else if (addr == 6'h13)
            used_bits = register_t'(ram_p::RAM_SIZE - 1) & ~register_t'(7);
        // ユーザーモードの領域の大きさ．メモリの容量(メモリ全体を領域にする場合の大きさ)までを表せるビットのうち，下位3ビットを除いたもの．
        // 8の倍数に揃えるのは，領域の末尾に命令の一部だけが入る形にしないため
        else if (addr == 6'h14)
            used_bits = register_t'(ram_p::RAM_SIZE * 2 - 1) & ~register_t'(7);
        // 例外ハンドラの番地
        else if (addr == 6'h15)
            used_bits = '1;
        // 例外の原因．原因の番号を表せるビット
        else if (addr == 6'h16)
            used_bits = register_t'(2 ** $bits(exception_cause_enum) - 1);
        // 割り込みハンドラの番地
        else if (addr == 6'h17) begin
            used_bits = '1;
        end
        // 割り込み周期
        else if (addr == 6'h18) begin
            used_bits = '1;
        end
        // タイマーが数えたサイクル数
        else if (addr == 6'h19) begin
            used_bits = '1;
        end
        // 空き
        else if (6'h1a <= addr && addr <= 6'h1b) begin
            used_bits = '0;
        end
        // フラグ．値を格納する命令がない
        else if (addr == 6'h1c)
            used_bits = '0;
        // 引数が格納されているレジスタの一つ目の番地
        else if (addr == 6'h1d)
            used_bits = '1;
        // 演算結果
        else if (addr == 6'h1e)
            used_bits = '1;
        // プログラムカウンタ．値はレジスタ配列ではなく命令の番地として別に持つ
        else if (addr == 6'h1f)
            used_bits = '0;
        // タクトスイッチ
        else if (addr == 6'h20)
            used_bits = 32'hf;
        // DIPスイッチ
        else if (addr == 6'h21)
            used_bits = 32'h3;
        // LED
        else if (addr == 6'h22)
            used_bits = 32'hf;
        // RGB LED
        else if (addr == 6'h23)
            used_bits = 32'h3f;
        // Pmod A
        else if (addr == 6'h24)
            used_bits = 32'hff;
        // Pmod B
        else if (addr == 6'h25)
            used_bits = 32'hff;
        // AR8〜AR13
        else if (addr == 6'h26)
            used_bits = 32'h3f;
        // I2C
        else if (addr == 6'h27)
            used_bits = 32'h7;
        // AR0〜AR7
        else if (addr == 6'h28)
            used_bits = 32'hff;
        // 空き
        else if (addr == 6'h29)
            used_bits = '0;
        // SPI
        else if (addr == 6'h2a)
            used_bits = 32'hf;
        // アナログピン
        else if (addr == 6'h2b)
            used_bits = '0;    // オミット
        // XADC
        else if (addr == 6'h2c)
            used_bits = '0;    // オミット
        // GPIO0〜GPIO7．どのピンにも出力しない
        else if (addr == 6'h2d)
            used_bits = '0;
        // GPIO8〜GPIO15
        else if (addr == 6'h2e)
            used_bits = 32'hff;
        // GPIO16〜GPIO23
        else if (addr == 6'h2f)
            used_bits = 32'hff;
        // GPIO24〜GPIO26
        else if (addr == 6'h30)
            used_bits = 32'h7;
        // UART．使うビットは，値を保持する，橋渡し回路の状態を写すビット(16〜25ビット目)である
        // 書き込む値のビット(0〜9ビット目)は，指示や通知として橋渡し回路へ伝わり，値を保持せず常に0として読む
        else if (addr == 6'h31)
            used_bits = 32'h03ff_0000;
        // 空き
        else if (6'h32 <= addr && addr <= 6'h34)
            used_bits = '0;
        // 定義されていない
        else
            used_bits = '0;
    endfunction
    function util_p::bool_t is_partially_reflected(  // そのアドレスのレジスタが，読み書きの両方ができ，書き込んだ値の一部のビットだけが反映されるレジスタか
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

    function util_p::bool_t is_kernel_only(  // そのアドレスのレジスタが，カーネルモードでだけ読み書きできるレジスタか
        machine_p::addr_t addr
    );
        is_kernel_only =
            // システムコールハンドラの番地と，カーネルモードからの戻り先
            addr == 6'h11 || addr == 6'h12
            // または，ユーザーモードの領域の先頭の番地と大きさ(ユーザーモードのプログラムに，領域を変えさせない)
            || addr == 6'h13 || addr == 6'h14
            // または，例外ハンドラの番地と例外の原因(ユーザーモードの例外はOSが扱うため．ユーザーモードのプログラムに例外の飛び先を変えさせない)
            || addr == 6'h15 || addr == 6'h16
            // または，割り込みハンドラの番地(ユーザーモードのプログラムに，割り込みの飛び先を変えさせない)
            || addr == 6'h17
            // または，割り込み周期(ユーザーモードのプログラムに，割り込みを止めさせない)
            || addr == 6'h18
            // または，タイマーが数えたサイクル数(ユーザーモードのプログラムに，割り込みを遅らせない)
            || addr == 6'h19
            // または，周辺機器のレジスタ(OSが状態を持つため，ユーザーモードのプログラムに書き換えさせない)
            || addr >= 6'h20;
    endfunction
    function util_p::bool_t is_readable_in_mode(  // そのアドレスのレジスタが，指定した動作状態で読み込み可能か
        logic             kernel_mode,  // カーネルモードか(0ならユーザーモード)
        machine_p::addr_t addr
    );
        is_readable_in_mode =
            // カーネルモードで読み込める
            is_readable(addr)
            // かつ，カーネルモードであるか，カーネルモードでだけ読み書きできるレジスタではない
            && (kernel_mode || !is_kernel_only(addr));
    endfunction
    function util_p::bool_t is_writable_in_mode(  // そのアドレスのレジスタが，指定した動作状態で書き込み可能か
        logic             kernel_mode,  // カーネルモードか(0ならユーザーモード)
        machine_p::addr_t addr
    );
        is_writable_in_mode =
            // カーネルモードで書き込める
            is_writable(addr)
            // かつ，カーネルモードであるか，カーネルモードでだけ読み書きできるレジスタではない
            && (kernel_mode || !is_kernel_only(addr));
    endfunction

    // 命令のデコード時点で分かる情報(命令種別・func・レジスタ番地)と動作状態から，その命令が実行可能かを
    // 判定する．
    function util_p::bool_t is_instruction_executable(
        logic             kernel_mode,  // 命令を実行する動作状態がカーネルモードか(0ならユーザーモード)
        logic             pc_valid,     // 命令を，命令を置ける番地から取得できたか
        machine_p::type_t m_type,
        machine_p::func_t func,
        machine_p::addr_t rs1,
        machine_p::addr_t rs2,
        machine_p::addr_t rd,
        machine_p::imm_t  imm
    );
        // 範囲外から取得した命令は，中身がnop()相当であっても実行不可扱いにする
        if (!pc_valid) begin
            is_instruction_executable = util_p::FALSE;
        // rs1・rs2・rdは命令の種類によらず機械語中に必ず存在するフィールドのため，命令が
        // 実際には使わない番地であっても，レジスタ配列の宣言範囲を超えていれば無条件に
        // 実行不可扱いにする(範囲外番地を読み出さないようにするため)．immは番地として
        // 使われる箇所(DIV・DIVUの余り書き込み先)が使用時に限られ，そこで個別にチェック済みのためここでは見ない
        end else if (rs1 > REGISTER_MAX_ADDR || rs2 > REGISTER_MAX_ADDR || rd > REGISTER_MAX_ADDR) begin
            is_instruction_executable = util_p::FALSE;
        end else begin
            unique case (m_type)
                // 処理を実行しないだけなので，funcがNOPであれば常に有効
                N_TYPE: is_instruction_executable = (func == NOP);
                P_TYPE: begin
                    unique case (func)
                        // 単項演算: 読み出し元1つと書き込み先が有効か
                        NOT:
                            is_instruction_executable = is_readable_in_mode(kernel_mode, rs1) && is_writable_in_mode(kernel_mode, rd);
                        // 二項演算: 読み出し元2つと書き込み先が有効か
                        AND, OR, XOR, NAND, ADD, SUB, MUL:
                            is_instruction_executable = is_readable_in_mode(kernel_mode, rs1) && is_readable_in_mode(kernel_mode, rs2) && is_writable_in_mode(kernel_mode, rd);
                        // 割り算: 読み出し元2つと書き込み先(イミディエイトデータ使用時は余りの書き込み先も)が有効か
                        DIV, DIVU:
                            is_instruction_executable = is_readable_in_mode(kernel_mode, rs1) && is_readable_in_mode(kernel_mode, rs2) && is_writable_in_mode(kernel_mode, rd)
                                // イミディエイトデータを使わないなら，余りを書き込まないため判定しない
                                && (!imm[32]
                                    // 余りの書き込み先の番地が，イミディエイトデータ全体で上限以下である
                                    // (下位6ビットだけで判定すると，上限を超える番地が下位6ビットで折り返した番地として通るため)
                                    || (imm[31:0] <= REGISTER_MAX_ADDR
                                        // かつ，その番地が書き込み可能である(上限以下のため下位6ビットで表せる)
                                        && is_writable_in_mode(kernel_mode, imm[5:0])));
                        // それ以外は不正な命令として無効扱い
                        default: is_instruction_executable = util_p::FALSE;
                    endcase
                end
                S_TYPE: begin
                    unique case (func)
                        // シフト系: イミディエイトデータ使用時は読み出し元1つ，未使用時は読み出し元2つと書き込み先が有効か
                        SLL, SRL, SLA, SRA:
                            is_instruction_executable = imm[32]
                                ? (is_readable_in_mode(kernel_mode, rs1) && is_writable_in_mode(kernel_mode, rd))
                                : (is_readable_in_mode(kernel_mode, rs1) && is_readable_in_mode(kernel_mode, rs2) && is_writable_in_mode(kernel_mode, rd));
                        // それ以外は不正な命令として無効扱い
                        default: is_instruction_executable = util_p::FALSE;
                    endcase
                end
                A_TYPE: begin
                    unique case (func)
                        // 代入系: イミディエイトデータ使用時は書き込み先のみ，未使用時は読み出し元と書き込み先が有効か
                        MOV:
                            is_instruction_executable = imm[32]
                                ? is_writable_in_mode(kernel_mode, rd)
                                : (is_readable_in_mode(kernel_mode, rs1) && is_writable_in_mode(kernel_mode, rd));
                        // それ以外は不正な命令として無効扱い
                        default: is_instruction_executable = util_p::FALSE;
                    endcase
                end
                F_TYPE: begin
                    unique case (func)
                        // 分岐系: 読み出し元2つが有効で，かつ分岐先はイミディエイトデータでの指定に限る
                        EQ, NE, LT, GT, ELT, EGT, LTU, GTU, ELTU, EGTU:
                            is_instruction_executable = is_readable_in_mode(kernel_mode, rs1) && is_readable_in_mode(kernel_mode, rs2) && imm[32];
                        // それ以外は不正な命令として無効扱い
                        default: is_instruction_executable = util_p::FALSE;
                    endcase
                end
                J_TYPE: begin
                    unique case (func)
                        // ジャンプ・関数呼び出し: ジャンプ先をイミディエイトデータで指定するか，読み出し元が有効か
                        JMP, CALL: is_instruction_executable = imm[32] || is_readable_in_mode(kernel_mode, rs1);
                        // 関数リターンは引数を使わないので，デコード時点では常に有効(実行時にも別途判定する)
                        RET:       is_instruction_executable = util_p::TRUE;
                        // システムコールは引数を使わず，どちらの動作状態でも有効
                        SYSCALL:   is_instruction_executable = util_p::TRUE;
                        // カーネルモードからの復帰は引数を使わず，カーネルモードでだけ有効
                        SYSRET:    is_instruction_executable = kernel_mode;
                        // それ以外は不正な命令として無効扱い
                        default:   is_instruction_executable = util_p::FALSE;
                    endcase
                end
                M_TYPE: begin
                    unique case (func)
                        // メモリ読み込み: 書き込み先が有効で，かつ読み込みアドレスをイミディエイトデータで
                        // 指定するか読み出し元が有効か
                        RM:      is_instruction_executable = is_writable_in_mode(kernel_mode, rd) && (imm[32] || is_readable_in_mode(kernel_mode, rs1));
                        // メモリ書き込み: 書き込むデータの読み出し元が有効で，かつ書き込みアドレスを
                        // イミディエイトデータで指定するか読み出し元が有効か
                        WM:      is_instruction_executable = is_readable_in_mode(kernel_mode, rs2) && (imm[32] || is_readable_in_mode(kernel_mode, rs1));
                        // レジスタ相対のメモリ読み込み: 書き込み先と番地の基準になる読み出し元が有効で，
                        // かつ番地に足すイミディエイトデータを指定しているか
                        RMR:     is_instruction_executable = is_readable_in_mode(kernel_mode, rs1) && is_writable_in_mode(kernel_mode, rd) && imm[32];
                        // レジスタ相対のメモリ書き込み: 書き込むデータと番地の基準になる読み出し元が有効で，
                        // かつ番地に足すイミディエイトデータを指定しているか
                        WMR:     is_instruction_executable = is_readable_in_mode(kernel_mode, rs1) && is_readable_in_mode(kernel_mode, rs2) && imm[32];
                        // それ以外は不正な命令として無効扱い
                        default: is_instruction_executable = util_p::FALSE;
                    endcase
                end
                // 定義されていない命令タイプは無効扱い
                default: is_instruction_executable = util_p::FALSE;
            endcase
        end
    endfunction
endpackage

// インターフェース定義

`endif
