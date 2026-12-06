`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company:
// Engineer:
//
// Create Date: 2025/04/20 16:41:07
// Design Name:
// Module Name: alu_sv
// Project Name:
// Target Devices:
// Tool Versions:
// Description:
//
// Dependencies:
//
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
//
//////////////////////////////////////////////////////////////////////////////////


`include "rom.svh"
`include "decoder.svh"
`include "alu.svh"
`include "ram.svh"
`include "machine.svh"
`include "register.svh"

// ===== 命令パイプライン処理の概要 =====
//
// ----- 段の構成 -----
// 命令は次の4段を1サイクルずつ進み，各段は別々の命令を同時に処理する．
// 確認段・実行段は2本のパイプラインを持ち，条件を満たす連続した2命令を同じサイクルに処理する(以下，同時実行と書く)．
// 分岐・ジャンプや複数サイクルかかる命令がなければ，毎サイクル1〜2命令ずつ実行が終わる．
// - 取得段: 取得用のプログラムカウンタ(fetch_pc)が指す命令を，ROMかメインメモリから読み出す．
//   ROMからは，番地入力へ読み出す命令の番地を与えると(以下，ROMへ番地を出すと書く)，次のサイクルに命令が確定する
//   (クロックに同期した読み出しのため)．ROMは読み出しポートを2つ持ち，偶数番地とその次の奇数番地の2命令を
//   1組として同時に読み出す(以下，この2命令を組と書く)．fetch_pcが奇数番地のときは，組のうち奇数番地の命令だけを使う．
//   メインメモリからは，パイプラインが空になってから1命令ずつ読み出す(理由はこの概要の「命令の読み出し先」を参照)
// - 取り込み段: 取得した命令(ROMからは最大2命令)を命令キューの末尾へ取り込む
// - 確認段: 命令キューの先頭の命令(以下，先頭と書く)が実行できるかを確認し，レジスタから値を読み出して実行段へ渡す．
//   命令キューで先頭の次にある命令(以下，2番目と書く)が同時実行の条件を満たせば，先頭と同じサイクルに渡す
// - 実行段: 命令を実行する．メモリの応答待ちや割り算の完了待ちなど，複数サイクルかかる命令の
//   実行中は，確認段の命令を待たせる．同時実行する2命令のうち，先頭の命令は1本目のパイプラインで，2番目の命令は
//   2本目のパイプラインで実行する．2本目は，1サイクルで完了しレジスタへ書き込む以外の動作を持たない命令(以下，単純な演算と書く)
//   だけを扱う
//
// ----- 2本目の命令の完了 -----
// 2本目の命令は1サイクルで演算できるが，1本目の命令が完了するサイクルに合わせて完了する(1本目の命令でCPUが停止すれば完了しない．
// ユーザーモードの命令は同時実行しないため，例外ハンドラへ飛んで完了しなくなる2本目の命令はない)．
// 1本目より先に完了させない理由は次のとおり
// - 1本目の命令でCPUが停止した場合に，それより後にある2本目の命令の結果をレジスタに残さないため
// - ピンへ出力するレジスタへの書き込みを，1本目の命令の動作より先に外部へ出さないため
// - 後の命令は1本目の命令が完了するまで実行段へ進めず，先に書き込んでも速くならないため
// 2本目の結果は，完了した次のサイクルにレジスタへ書き込み，同じサイクルに後の命令が1本目で完了して同じレジスタへ書き込む場合は，
// 後の命令の結果を残す．1本目の結果のように完了したサイクルに書き込まないのは，
// 1本目の結果に加えて2本目の演算結果も全レジスタの書き込み値の選択へ配ると，配線が混み合い，
// 2本目の演算回路からの経路が1クロックに収まらないため
//
// ----- 実行可否の確認 -----
// 実行可否の確認は，命令のデコード時点で分かる情報(命令種別・func・レジスタ番地など)は確認段
// でalu.svh::is_instruction_executable()により一括判定する．レジスタの値そのものに基づく
// 判定は値が確定するまで行えないため，値が確定する実行段で個別に判定する．
//
// ----- 例外 -----
// 実行できない命令や範囲外の番地など，命令をそのまま実行できない事象(以下，例外と書く)は，取得段・確認段・実行段のいずれかで検出する．
// 例外を検出したときの動作は，動作状態によって次のとおり異なる
// - カーネルモード: CPUを停止する
// - ユーザーモード: 例外を起こした命令のプログラムカウンタをKRETへ，原因をECAUSEへ書き込み，カーネルモードへ切り替えて，
//   EENTRYが示す例外ハンドラの番地から取得し直す(以下，例外ハンドラへ飛ぶと書く)．
//   ユーザーモードの命令はパイプラインが空になってから1命令ずつ取得するため(この概要の「命令の読み出し先」を参照)，
//   例外を起こした命令より後の命令はパイプラインにない．このため，例外ハンドラへ飛ぶときに後の命令を取り消す必要はなく，
//   例外を起こした命令自身がレジスタ・メモリへ書き込まないようにするだけでよい
//
// ----- 割り込み -----
// タイマーは，TINTERVAL(割り込み周期)が0以外の間，サイクル数をTCOUNTに数え，割り込み周期に達するたびにTCOUNTを0に戻して割り込みを保留中にする．
// 命令がTCOUNTへ書き込むと，タイマーは書き込んだ値から数え，保留中の割り込みを取り消す．
// 割り込みが保留中のときの動作は，動作状態とTINTERVALによって次のとおり異なる
// - カーネルモード: 保留中のままにする．OSの処理の途中で，別のプログラムのための処理がOSの変数を書き換えないようにするため
// - ユーザーモードで，TINTERVALが0: 保留中のままにする．TINTERVALを0にするとタイマー割り込みを止めるため，0にする前に保留中になった割り込みでも飛ばない
// - ユーザーモードで，TINTERVALが0以外: パイプラインが空になり，次の命令を取得し始める時点で，取得しようとした命令のプログラムカウンタをKRETへ書き込み，
//   カーネルモードへ切り替えて，IENTRYが示す割り込みハンドラの番地から取得し直す(以下，割り込みハンドラへ飛ぶと書く)．
//   前の命令はすべて完了し，取得しようとした命令も取得前のため，割り込みハンドラへ飛ぶときに取り消す命令はない
//
// ----- フォワーディング -----
// 前の命令の結果を使う後の命令は，確認段でレジスタからオペランドを読み出す．ただし，前の命令がレジスタへ書き込んだ値は，書き込んだ次のサイクルから読める．
// このため，前の命令がまだ結果を書き込み終えていなければ，読み出した値の代わりにその結果をオペランドとして受け取る(フォワーディング)．
// 後の命令が結果を受け取るサイクルと段は，前の命令の種類と，後の命令が確認段にいたサイクルの組み合わせで次のように決まる．
// - 1本目の1サイクルで終わる命令の結果: その命令が完了したサイクルで後の命令が確認段にいれば，
//   その次のサイクルに実行段で演算する前に受け取る
// - 1本目の複数サイクルかかる命令の結果: その命令が完了したサイクルで後の命令が確認段にいれば，
//   同じサイクルに確認段でレジスタの値の代わりに受け取る
// - 2本目の命令の結果: その命令が完了したサイクルで後の命令が確認段にいれば，
//   その次のサイクルに実行段で演算する前に受け取る
// - 2本目の命令の結果: その命令が完了した次のサイクル(レジスタへ書き込むサイクル)で後の命令が確認段にいれば，
//   同じサイクルに確認段でレジスタの値の代わりに受け取る
// 1サイクルで終わる命令の結果をパイプラインごとに保持して次のサイクルに受け取るのは，完了したサイクルに確認段で受け取ると，
// 演算結果から確認段の比較・選択を経て実行段の入力に至る経路が1クロックを超えるため．
// 確認段で受け取る結果は，メモリ・除算IPの出力や，掛け算と2本目の命令の結果を保持するレジスタから出る値であり，経路が短い
//
// ----- 分岐・ジャンプでの取得し直し -----
// 取得段は，分岐・ジャンプの後も順番どおりに次の番地を取得していく．行き先が順番どおりでないと分かった時点で，
// それより後に取得していた命令を捨て，飛び先の番地の命令から順に取得し直す．
// 行き先が分かる時点は，次のとおり命令によって異なる．以下，飛び先がイミディエイトデータで指定されたJMP・CALLを，即値のジャンプと書く
// - ROMから届いた即値のジャンプ: 飛び先が命令だけから分かるため，ROMから届いた時点(取り込み段)．
//   この時点で取得し直すことを，以下，先行取得と書く．先行取得した命令は，実行段では取得し直さない．
//   組の2命令とも使う場合に偶数番地の命令が先行取得する即値のジャンプなら，奇数番地の命令は実行しない命令になるため，確認段で読み飛ばす
// - それ以外のジャンプ系の命令と，成立した分岐: 実行段で完了した時点
// - 成立しなかった分岐: 行き先が順番どおりのため取得し直さず，取得していた命令をそのまま実行する
//
// ----- 命令の読み出し先 -----
// 命令は，カーネルモードではROMから，ユーザーモードではメインメモリの領域から読み出す
// (領域の扱いは「ユーザーモードでの番地の変換」を参照)．メインメモリは，読み出しポートを実行段と
// 共用し，応答を待つ必要があり，読み出しも1回32ビットである．このため，メインメモリの命令はパイプラインが
// 空になってから，64ビットの命令をイミディエイトデータ・命令語の順に2回に分けて読み，1命令ずつ実行する．
module alu_sv (
    input logic clk,
    input logic resetn,

    // ROMの読み出しポート．rom_read1で組の偶数番地の命令を，rom_read2で奇数番地の命令を読む
    rom_read_if.master rom_read1,
    rom_read_if.master rom_read2,
    command_if.master command,

    // メモリ読み込みインターフェース
    ram_read_if.master ram_read,
    // メモリ書き込みインターフェース
    ram_write_if.master ram_write,

    input  logic [3:0] btn,
    input  logic [1:0] sw,
    output logic [3:0] led,
    output logic [5:0] rgb_led,

    // 符号あり割り算回路用(DIV)
    output logic [31:0] div_divisor_tdata,
    output logic        div_divisor_tvalid,
    output logic [31:0] div_dividend_tdata,
    output logic        div_dividend_tvalid,
    input  logic [63:0] div_dout_tdata,
    input  logic        div_dout_tvalid,

    // 符号なし割り算回路用(DIVU)
    output logic [31:0] divu_divisor_tdata,
    output logic        divu_divisor_tvalid,
    output logic [31:0] divu_dividend_tdata,
    output logic        divu_dividend_tvalid,
    input  logic [63:0] divu_dout_tdata,
    input  logic        divu_dout_tvalid,

    // Pmod A・Pmod B
    output logic [7:0] ja,
    output logic [7:0] jb,

    // Arduino
    output logic [7:0] ar,        // AR0(ar[0])〜AR7(ar[7])
    output logic        a,        // 単体のデジタルI/Oピン
    output logic        ar_sda,
    output logic        ar_scl,
    output logic        ck_mosi,
    output logic        ck_sck,
    output logic        ck_ss,
    input  logic        ck_miso,

    // Ethernetモジュール(W5100S)．ArduinoヘッダーのAR8〜AR13につなぐ
    input  logic        eth_intn,  // INTn(AR8)
    output logic        eth_rstn,  // RSTn(AR9)
    output logic        eth_csn,   // CSn(AR10)
    output logic        eth_mosi,  // MOSI(AR11)
    input  logic        eth_miso,  // MISO(AR12)
    output logic        eth_sck,   // SCK(AR13)

    // UARTの橋渡し回路(PSのUART0を使って，USBのシリアル通信でバイトを送受信する)
    output logic        uart_tx_push,       // この信号が1のサイクルに，送信するデータを送信バッファへ入れるよう橋渡し回路へ指示する
    output logic [7:0]  uart_tx_data,       // 送信するデータ
    input  logic        uart_tx_not_full,   // 送信バッファに空きがあるか(1:ある)
    output logic        uart_rx_pop,        // この信号が1のサイクルに，受信バッファの先頭のバイトを読み終えたことを橋渡し回路へ伝える
    input  logic [7:0]  uart_rx_head,       // 受信バッファの先頭のバイト
    input  logic        uart_rx_not_empty,  // 受信バッファに受信したバイトがあるか(1:ある)

    // ラズパイヘッダー
    output logic [26:8] gpio
    );

    // import文
    import alu_p::*;
    import ram_p::*;
    import machine_p::*;
    import util_p::*;

    // レジスタの初期値．FPGAのコンフィグ直後の値とリセット時の値を兼ねており，
    // どちらの経路で初期化されても同じ状態から始まる
    localparam register_t REGISTER_INIT[REGISTER_MAX_ADDR:0] = '{
        // スタックはカーネル用の範囲の末尾から番地の小さい方へ伸ばす．スタックポインタは最後に積んだ値の番地を指すため，
        // 何も積んでいない初期状態では，範囲の末尾のすぐ上の番地にしておく
        SP_ADDR:  register_t'(KERNEL_MEMORY_SIZE),
        // Arduino SPIのSSはアクティブLowのため，非選択を表すHighにする
        SPI_ADDR: 32'h1,
        // EthernetモジュールのRSTn・CSnはアクティブLowのため，非リセット・非選択を表すHighにする
        AR8_13_ADDR: 32'h6,
        default:  '0
    };

    // 内部レジスタ
    register_t register[REGISTER_MAX_ADDR:0] = REGISTER_INIT;

    // レジスタの使わないビット(used_bits)を常に0に保つための前提を，組み立て時に確かめる
    for (genvar i = 0; i <= REGISTER_MAX_ADDR; i++) begin : g_register_used_bits_check
        // 前提: 初期値が，使わないビットに1を持たない
        // 1を持つと，初期値と毎サイクルの0の代入が食い違い，そのビットが定数にならない
        if ((REGISTER_INIT[i] & ~used_bits(i)) != '0) begin
            $error("レジスタの初期値が，使わないビットに1を持っています");
        end
    end

    // 外部ピンからの非同期入力の準安定状態を消す2段のシフトレジスタ(添字1が後段)
    (* ASYNC_REG = "TRUE" *) logic [1:0][3:0] btn_sync = '0;  // タクトスイッチ
    (* ASYNC_REG = "TRUE" *) logic [1:0][1:0] sw_sync = '0;   // DIPスイッチ
    (* ASYNC_REG = "TRUE" *) logic [1:0] miso_sync = '0;      // Arduino SPIのMISO
    (* ASYNC_REG = "TRUE" *) logic [1:0] eth_intn_sync = '0;  // EthernetモジュールのINTn
    (* ASYNC_REG = "TRUE" *) logic [1:0] eth_miso_sync = '0;  // EthernetモジュールのMISO

    // カーネルモードで例外を検出して停止していることを表すフラグ．立っている間は下のリセット
    // ブロックの中身を毎サイクル実行し続けて停止状態を保ち，外部からのリセット(resetn)が
    // 入るまで下りない．
    // このフラグを下ろす代入は，下のリセット処理の中(if (!resetn)の中)以外に置かないこと
    // (停止状態から自力で抜けると，外部からのリセットを経ずに同じ命令を再実行する動作になる)．
    logic is_halted = 1'b0;

    // 動作状態がカーネルモードか(0ならユーザーモード)．リセット直後と停止中はカーネルモードにする．
    // 確認段は，命令の実行可否をこの値で判定する．
    // 取得段と実行段は，ユーザーモードのときだけ，命令の取得とメモリの読み書きの番地をメインメモリ上の番地へ変換する
    // (「ユーザーモードでの番地の変換」を参照)．
    // 動作状態を変えるのは，システムコールの命令(SYSCALL)・カーネルモードからの復帰の命令(SYSRET)と，ユーザーモードで例外ハンドラ・割り込みハンドラへ飛ぶ処理である．
    // SYSCALL・SYSRETは実行段で完了したときに，後の命令(それより後に取得していた命令)を捨て，飛び先の命令から取得し直す．
    // ユーザーモードで例外ハンドラ・割り込みハンドラへ飛ぶ処理も，ハンドラの番地から取得し直す
    // (例外を起こした命令より後の命令はなく，割り込みハンドラへ飛ぶのはパイプラインが空のときである)．
    // このため，動作状態を変える前に確認段で判定された後の命令は，実行されない．
    // また，SYSCALL・SYSRETは他の命令と同時実行せず(同時実行する2命令の先頭にも2番目にもならない)，
    // ユーザーモードの命令は，1命令ずつ実行し同時実行しない．
    // このため，同時実行する2命令の動作状態は常に同じになる
    logic kernel_mode = 1'b1;

    // ===== ユーザーモードでの番地の変換(組み合わせ回路) =====
    // ユーザーモードでは，命令の取得とメモリの読み書きの番地を，OSが割り振ったメインメモリの領域の先頭を0とする
    // バイト単位の番地(以下，領域の中の番地と書く)として扱う．プログラムカウンタpの命令は，領域の中の番地p × 8に置く．
    // 領域の中の番地に領域の先頭の番地(UBASE)を足して，メインメモリ上の番地を求める．
    // 領域の中の番地は0から領域の大きさ(USIZE) - 1までのため，次の場合を範囲外とする
    // - 領域の中の番地が，領域の大きさ以上である
    // - メインメモリ上の番地が，メモリの容量を超える
    // カーネルモードでは番地を変換せず，命令が指定した番地をそのままメインメモリ上の番地とする．
    //
    // 領域の先頭の番地と領域の大きさは，レジスタの値を直接読み，まだ書き込まれていない前の命令の結果は使わない．
    // それでも書き換えた後の値を読める理由は次のとおり
    // - ユーザーモードでは，領域の先頭の番地と領域の大きさのレジスタを書き換える命令を実行できない
    // - カーネルモードで書き換えてからユーザーモードへ移るSYSRETは，前の命令の結果がすべてレジスタへ書き込まれてから完了する．
    //   番地を変換するのは，SYSRETが完了した次のサイクルからである

    // 範囲の判定で，領域の先頭の番地と領域の中の番地を足す加算のビット幅．アドレスバス幅に，桁上がりの1ビットを加える．
    // 足した結果を使うのは，領域の中の番地が領域の大きさ未満の場合だけである．
    // 領域の先頭の番地のレジスタはメモリの容量未満の値，領域の大きさのレジスタはメモリの容量以下の値だけを持つ(使うビットを限っているため)．
    // このため，足す2つの番地はどちらもメモリの容量未満でアドレスバス幅に収まり，足した結果は加算のビット幅に収まる
    localparam int USER_SUM_WIDTH = $bits(ram_p::address_bus_t) + 1;

    // 指定した領域の中の番地が，範囲内か
    function automatic util_p::bool_t user_address_in_range(
        register_t address  // 領域の中の番地
    );
        user_address_in_range =
            // 領域の大きさ未満である(32ビット全体で比べ，負の値を足して折り返した番地も範囲外にする)
            address < register[USIZE_ADDR]
            // かつ，メインメモリ上の番地がメモリの容量を超えない
            // (領域の大きさ未満の番地は加算のビット幅に収まるため，その幅へ切り詰めて足す)
            && util_p::is_within_bit_width(
                   USER_SUM_WIDTH'(register[UBASE_ADDR]) + USER_SUM_WIDTH'(address),
                   $bits(ram_p::address_bus_t));
    endfunction

    // 指定した領域の中の番地に対応する，メインメモリ上の番地．範囲内の番地についてだけ意味を持つ
    function automatic ram_p::address_bus_t user_ram_address(
        register_t address  // 領域の中の番地
    );
        // 範囲内ならメインメモリ上の番地はアドレスバス幅に収まるため，その幅で足す
        user_ram_address = ram_p::address_bus_t'(register[UBASE_ADDR]) + ram_p::address_bus_t'(address);
    endfunction

    // ===== 取得段: ROMからの命令の取得 =====

    // 順番どおりに取得していく場合に，次にROMへ出す番地．
    // プログラムカウンタはROMの外(メインメモリなど)も指すため，ROMへ渡せる幅(pc_bus_t)ではなく，
    // 命令から読み出せるプログラムカウンタと同じ32ビットのregister_tで持つ(以下の番地も同様)．
    // 分岐・ジャンプの飛び先と，例外ハンドラ・割り込みハンドラの番地はこの番地へ書き込まず，取得し直す飛び先・先行取得の飛び先それぞれを控えるレジスタに置く．
    // ROMへ出す番地(fetch_pc)を選ぶときに，控えた飛び先をこの番地と置き換える．
    // この番地を持つレジスタは，ROMを作る多数のブロックRAMへ番地を配るために合成で多数複製される．
    // 飛び先を書き込むと，分岐の比較結果から全ての複製までの経路が1クロックに収まらないため．
    // なお，置き換える形でも，飛び先をROMへ出すサイクルは書き込む場合と変わらない
    register_t fetch_next_pc = '0;
    // 前のサイクルに，取得し直すと決まったか．次のどちらかで決まり，決まった次のサイクルに飛び先から取得し直す
    // - 実行段が分岐・ジャンプで後の命令を捨てた
    // - ユーザーモードで例外ハンドラか割り込みハンドラへ飛んだ
    logic redirect_pending = 1'b0;
    // 前のサイクルに求めた，取得し直す飛び先(実行段が求めた分岐・ジャンプの飛び先か，例外ハンドラ・割り込みハンドラの番地)．redirect_pendingが1のときだけ意味を持つ
    register_t redirect_pc = '0;
    // 前のサイクルに，先行取得する即値のジャンプがROMから届いたか．届いた次のサイクルに飛び先から取得する．
    // メインメモリから届いた即値のジャンプは先行取得しないため，ここには含まない
    logic early_jump_pending = 1'b0;
    // 前のサイクルに届いた，先行取得する即値のジャンプの飛び先．early_jump_pendingが1のときだけ意味を持つ
    register_t early_jump_pc = '0;

    // このサイクルにROMへ出す番地(次に取得する命令のプログラムカウンタ)．
    // 飛び先を控えていればその番地を，控えていなければ順番どおりの番地を選ぶ
    register_t fetch_pc;
    assign fetch_pc =
        // 取得し直すと決まった次のサイクルは，取得し直す飛び先．
        // 先行取得の飛び先も控えている場合は，こちらを優先する．
        // 実行段が後の命令を捨てるとき，同じサイクルに届いた先行取得する即値のジャンプも捨てられるため
        // (例外ハンドラ・割り込みハンドラへ飛ぶのはユーザーモードで，ROMから命令が届かないため，先行取得の飛び先とは重ならない)
        redirect_pending     ? redirect_pc
        // 先行取得する即値のジャンプが届いた次のサイクルは，その飛び先
        : early_jump_pending ? early_jump_pc
        // それ以外は，順番どおりの番地
        : fetch_next_pc;
    // このサイクルにROMから命令が届いたか(前のサイクルにROMへ番地を出したか)
    logic rom_arrived = 1'b0;
    // 前のサイクルにROMへ出したfetch_pc．偶数番地なら，届いた組の2命令をこの番地とその次の番地の命令として使う．
    // 奇数番地なら，組のうち奇数番地(rom_read2)の命令だけを，この番地の命令として使う
    register_t rom_arrived_pc = '0;
    // このサイクルにROMから届いた命令のうち，使う命令数(0〜2)．
    // ROMの出力によらず，前のサイクルまでのレジスタだけで決まる(取り込む位置を決める経路を伸ばさないため)
    logic [1:0] rom_arrived_num;
    assign rom_arrived_num =
        // ROMから命令が届いていなければ，使う命令はない
        !rom_arrived        ? 2'd0
        // 奇数番地をROMへ出していれば，組のうち奇数番地の命令だけを使う
        : rom_arrived_pc[0] ? 2'd1
        // 偶数番地をROMへ出していれば，組の2命令とも使う
        : 2'd2;

    // fetch_pcが，ROMへ渡せる幅(pc_bus_t)に収まっているか．
    // 組の偶数番地が収まれば，最下位ビットだけを1にした奇数番地も同じビット幅に収まる
    util_p::bool_t fetch_pc_fits;
    assign fetch_pc_fits = util_p::is_within_bit_width(fetch_pc, $bits(rom_p::pc_bus_t));
    // fetch_pcが指す命令をROMから取得するか．ROMから取得するのは，カーネルモードでfetch_pcがROMへ渡せる幅に収まる場合だけである．
    // それ以外(カーネルモードでROMへ渡せる幅に収まらない番地と，ユーザーモードのすべての番地)はROMへ出さない
    util_p::bool_t fetch_from_rom;
    assign fetch_from_rom = kernel_mode && fetch_pc_fits;

    // ===== 命令キュー(取り込み段から確認段への受け渡し) =====
    // ROMは番地を出した次のサイクルに，その番地の命令を出力する．出力を止める手段がないため，
    // 確認段が命令を待たせている間にROMから出力された命令を，失わないよう溜めておく．
    // 命令キューは，命令ごとの値を持つ複数の配列と，命令数で構成する．
    // 各配列の同じ添字の要素をまとめたものが，1命令ぶんの位置に当たる．
    // 添字が小さい位置ほど，先に取得した命令(プログラム上で先に実行する命令)が入る．
    // 実行段の命令は含まない．
    // 確認段の命令は，実行段へ渡すか読み飛ばすと命令キューから取り除く．
    // 先頭(添字0)が常に確認段の命令(次に実行段へ渡す命令)になるよう，取り除くたびに残りを取り除いた命令数ぶん前へ詰める．
    // 先頭の位置が変わるリングバッファにしないのは，先頭を選ぶ回路が確認段の手前に入り，経路が伸びるため

    // 命令キューに置ける命令数．ROMへ番地を出すかを前のサイクルまでのレジスタだけで決めながら，
    // 同時実行で毎サイクル2命令ずつ流すには，ROMから毎サイクル1組を取得し続ける必要がある．
    // そのためには，確認段の2命令と読み出し中の組(2命令)に加えて，次に取得する組(2命令)ぶんの空きが要る
    localparam int QUEUE_DEPTH = 6;

    // 命令キューの機械語
    machine_p::machine_t queue_instruction[QUEUE_DEPTH] = '{default: nop()};
    // 命令キューの命令のプログラムカウンタ
    register_t queue_pc[QUEUE_DEPTH] = '{default: '0};
    // 命令キューの命令を，命令を置ける番地(ROMの実容量範囲内か，メインメモリから取得できる番地)から取得できたか
    logic queue_pc_valid[QUEUE_DEPTH] = '{default: 1'b1};
    // 命令キューの命令が，先行取得した即値のジャンプか．
    // 即値のジャンプでも，メインメモリから届いたものは先行取得しないため，命令の内容だけでは決まらない
    logic queue_early_jump[QUEUE_DEPTH] = '{default: 1'b0};
    // 命令キューの命令を，実行せずに読み飛ばすか．組の偶数番地の命令が先行取得する即値のジャンプのとき，奇数番地の命令に付ける
    logic queue_skip[QUEUE_DEPTH] = '{default: 1'b0};
    // 命令キューに入っている命令数(0〜QUEUE_DEPTH)
    logic [$clog2(QUEUE_DEPTH + 1)-1:0] queue_count = '0;

    // このサイクルにROMへ番地を出すか．前のサイクルまでのレジスタだけで決め，実行段の完了待ちなどの判定を
    // 含めない(ROMの番地を出すまでの経路を伸ばさないため)
    logic fetch_request;
    assign fetch_request =
        // 取得用のプログラムカウンタが指す命令をROMから取得する
        fetch_from_rom
        // かつ，次のサイクルに届く組(最大2命令)を取り込む場所が命令キューに残る
        // (入っている命令と，このサイクルに届いた命令を除いても2命令ぶんの空きがある)
        && (queue_count + rom_arrived_num + 2 <= QUEUE_DEPTH);

    // ===== 確認段 =====

    // 確認段(命令キューの先頭)の命令をデコードする．命令キューが空の間のデコード結果は意味を持たない
    command_if command_next1();
    assign command_next1.machine = queue_instruction[0];
    decoder_sv decoder_sv_next1(
        .command(command_next1)
    );

    // 確認段に命令があるか
    logic check_occupied;
    assign check_occupied = (queue_count != 0);

    // 確認段の命令が実行できるか
    util_p::bool_t check_executable1;
    assign check_executable1 = is_instruction_executable(
        kernel_mode, queue_pc_valid[0], command_next1.m_type, command_next1.func,
        command_next1.rs1, command_next1.rs2, command_next1.rd, command_next1.imm
    );
    // 確認段の命令が，カーネルモードなら実行できるか．
    // ユーザーモードで実行できない命令の例外の原因を，カーネルモードでだけ実行できる命令か，不正な命令(カーネルモードでも実行できない命令)かに分けるのに使う
    util_p::bool_t check_executable1_in_kernel;
    assign check_executable1_in_kernel = is_instruction_executable(
        1'b1, queue_pc_valid[0], command_next1.m_type, command_next1.func,
        command_next1.rs1, command_next1.rs2, command_next1.rd, command_next1.imm
    );

    // 命令キューの2番目の命令(先頭と同時実行する候補)をデコードする．命令キューに2命令以上ない間のデコード結果は意味を持たない
    command_if command_next2();
    assign command_next2.machine = queue_instruction[1];
    decoder_sv decoder_sv_next2(
        .command(command_next2)
    );

    // 2番目の命令が実行できるか
    util_p::bool_t check_executable2;
    assign check_executable2 = is_instruction_executable(
        kernel_mode, queue_pc_valid[1], command_next2.m_type, command_next2.func,
        command_next2.rs1, command_next2.rs2, command_next2.rd, command_next2.imm
    );

    // 2本目のパイプラインで実行できる単純な演算か
    function automatic util_p::bool_t is_simple_operation(
        machine_p::type_t m_type,
        machine_p::func_t func
    );
        is_simple_operation =
            // 掛け算・割り算を除く演算系
            (m_type == P_TYPE && (func == AND || func == OR || func == XOR || func == NOT || func == NAND || func == ADD || func == SUB))
            // シフト系
            || (m_type == S_TYPE && (func == SLL || func == SRL || func == SLA || func == SRA))
            // 代入系
            || (m_type == A_TYPE && func == MOV);
    endfunction

    // 単純な演算が，第1・第2オペランドの値を実際に使うか．単純な演算以外の命令の判定結果は意味を持たない
    function automatic util_p::bool_t uses_rs1(
        machine_p::type_t m_type,
        machine_p::imm_t  imm
    );
        // イミディエイトデータを代入するMOV以外は使う
        uses_rs1 = !(m_type == A_TYPE && imm[32]);
    endfunction
    function automatic util_p::bool_t uses_rs2(
        machine_p::type_t m_type,
        machine_p::func_t func,
        machine_p::imm_t  imm
    );
        uses_rs2 =
            // NOT以外の演算系(二項演算)
            (m_type == P_TYPE && func != NOT)
            // シフト量をイミディエイトデータで指定しないシフト系
            || (m_type == S_TYPE && !imm[32]);
    endfunction

    // 先頭がrdへ書き込むか．同時実行してよいかの判定に使う．
    // 先頭が実行できない命令の場合，判定結果は意味を持たない．
    // 2番目には求めない(同時実行するのは，必ずrdへ書き込む単純な演算に限るため)
    util_p::bool_t check_writes_rd;
    assign check_writes_rd =
        // 演算系・シフト系・代入系
        command_next1.m_type == P_TYPE || command_next1.m_type == S_TYPE || command_next1.m_type == A_TYPE
        // メモリ読み込み
        || (command_next1.m_type == M_TYPE && (command_next1.func == RM || command_next1.func == RMR));
    // 先頭が割り算の余りを書き込むか．同時実行してよいかの判定に使う．書き込み先はimm[5:0]
    util_p::bool_t check_writes_remainder;
    assign check_writes_remainder =
        // 割り算である
        command_next1.m_type == P_TYPE && (command_next1.func == DIV || command_next1.func == DIVU)
        // かつ，余りの書き込み先をイミディエイトデータで指定している
        && command_next1.imm[32];

    // 引数で指定したレジスタの番地が，先頭が書き込むレジスタ(rdと割り算の余りの書き込み先)の番地と一致するか．
    // 2番目が読み書きするレジスタの番地を渡して，先頭の書き込みと重なるかを調べるのに使う．
    // 先頭が書き込まないレジスタとは一致させない(WMなどのrdフィールドに入る値で同時実行できなくならないようにするため)
    function automatic util_p::bool_t hits_check_write(
        machine_p::addr_t addr
    );
        hits_check_write =
            // 先頭が書き込むrdと同じ番地
            (check_writes_rd && addr == command_next1.rd)
            // 先頭が書き込む余りの書き込み先と同じ番地(番地の上限以下であることをis_instruction_executable()で確かめているため，下位6ビットで比べる)
            || (check_writes_remainder && addr == command_next1.imm[5:0]);
    endfunction

    // 同時実行する場合に，2番目の命令にオペランドとして読ませないレジスタの番地か
    function automatic util_p::bool_t blocks_second_read(
        machine_p::addr_t addr
    );
        blocks_second_read =
            // 先頭が書き込むレジスタ(同じサイクルに実行段へ渡す先頭の結果を，2番目が受け取る経路を設けないため)
            hits_check_write(addr)
            // 一部だけ反映されるレジスタ(実行段の命令がそのレジスタへ書き込み終えるのを待つ仕組み(partial_hazard)は，先頭の命令にだけ設けているため)
            || is_partially_reflected(addr);
    endfunction

    // 2番目の命令を先頭と同じサイクルに実行段へ渡すか(同時実行するか)．
    // 命令キューの値だけで決め，実行段の状態を含めない(取り除く命令数を決める経路を伸ばさないため)．
    // assignではなくalways_combで求めるのは，hits_check_write()が引数以外に読む値の変化でも求め直させるため
    util_p::bool_t check_pair;
    always_comb begin
        check_pair =
            // 命令キューに2命令以上ある
            queue_count >= 2
            // かつ，2命令とも実行できる(2番目が実行できない場合は同時実行せず，先頭に来たときに例外として扱う)
            && check_executable1 && check_executable2
            // かつ，2番目が2本目のパイプラインで実行できる単純な演算である
            && is_simple_operation(command_next2.m_type, command_next2.func)
            // かつ，先頭が分岐・ジャンプ以外の命令である(分岐の成立時に2番目の書き込みを取り消す経路を作らないため)．
            // 読み飛ばす命令は先行取得する即値のジャンプの次にしか置かれないため，2番目が読み飛ばす命令である場合もここで除かれる
            && command_next1.m_type != F_TYPE && command_next1.m_type != J_TYPE
            // かつ，2番目が第1オペランドを使う場合，その番地は2番目に読ませてよいレジスタである
            && !(uses_rs1(command_next2.m_type, command_next2.imm) && blocks_second_read(command_next2.rs1))
            // かつ，2番目が第2オペランドを使う場合，その番地は2番目に読ませてよいレジスタである
            && !(uses_rs2(command_next2.m_type, command_next2.func, command_next2.imm) && blocks_second_read(command_next2.rs2))
            // かつ，2番目の書き込み先は，先頭の書き込み先と別のレジスタである
            && !hits_check_write(command_next2.rd);
    end

    // 確認段の命令を，実行段へ渡さずに読み飛ばすか．
    // 実行しない命令のため，実行段の空き・一部だけ反映されるレジスタへの書き込み待ち・実行できるかの確認(例外の検出)のいずれにも関わらず取り除く
    logic check_skip;
    assign check_skip = check_occupied && queue_skip[0];

    // ===== 取得段: メインメモリからの命令の取得 =====

    // メインメモリから命令を読み出している最中か
    logic fetching_from_ram = 1'b0;
    // メインメモリから読み出し中のワードが命令の上位32ビット(命令語)か．0なら下位32ビット(イミディエイトデータ)
    logic fetching_upper_word = 1'b0;

    // ===== 実行段: 1本目のパイプライン =====
    // 1本目で実行中の命令と，その実行に使う値を保持する

    // 実行段に命令が入っているか．入っていない間も，実行段の各レジスタ(機械語や読み出し値など)はNOPなどへ
    // 書き換えず，最後に実行した命令の値を保持したままにする．実行段の値から求める組み合わせ回路の結果は，
    // このフラグが1の間だけ使い，0の間は求められた値を使わない
    logic ex_occupied = 1'b0;
    // 実行段の命令の番地．次の番地(CALLの戻り先を含む)を求めるのに使う
    register_t ex_pc = '0;
    // 実行段の命令が分岐なら，その飛び先(命令の番地にイミディエイトデータを足した番地)．確認段で求めておく．
    // 実行段で求めると，分岐の比較結果で飛び先を選ぶ回路の手前に加算器が入り，1クロックに収まらないため
    register_t branch_target_r = '0;
    // 実行段の命令の機械語．ex_occupiedが0の間は前回実行した命令の値が残ったままで，意味を持たない
    machine_p::machine_t current_instruction = nop();
    // 実行段の命令が，先行取得した即値のジャンプか．
    // 命令キューの先頭の命令が持つ同じ印を，実行段へ渡すときに引き継ぐ．
    // 先行取得した命令なら，実行段では取得し直さない
    logic ex_early_jump = 1'b0;

    register_t rs1_val_r = '0;        // 第1オペランドの読み出し値
    register_t rs2_val_r = '0;        // 第2オペランドの読み出し値
    machine_p::addr_t rd_addr_r = '0; // 書き込み先レジスタの番地
    machine_p::func_t func_r = '0;    // 命令の細分類(演算子・比較方法など)
    machine_p::imm_t imm_r = '0;      // イミディエイトデータ(使用可否のフラグを含む)
    machine_p::mask_t mask_r = '0;    // 書き込みバイトマスク

    // 1本目のパイプラインで直前に完了した1サイクル命令が書き込んだ値．次の命令がこの値を受け取る(フォワーディング)ために保持する．
    // 受け取った命令が実行段にある間は書き換えない(その間に完了する1サイクル命令はないため，自然に守られる)
    register_t ex1_alu_result_r = '0;
    // 2本目のパイプラインで直前に完了した命令の結果．1本目の結果と同じく次の命令が受け取るためと，
    // 完了した次のサイクルにレジスタへ書き込むために保持する
    register_t ex2_alu_result_r = '0;
    logic             ex2_write_pending = 1'b0;  // 2本目の結果をこのサイクルにレジスタへ書き込むか(前のサイクルに2本目の命令が完了したか)
    machine_p::addr_t ex2_pending_addr = '0;     // このサイクルに書き込む2本目の結果の書き込み先の番地

    // 指定した番地のレジスタの値．2本目の結果をこのサイクルに書き込む番地なら，書き込む値
    function automatic register_t register_value(
        machine_p::addr_t addr  // 読み出すレジスタの番地
    );
        register_value =
            // 2本目の結果をこのサイクルに書き込む番地なら，その結果
            (ex2_write_pending && ex2_pending_addr == addr) ? ex2_alu_result_r
            // それ以外は，レジスタの値
            : register[addr];
    endfunction
    // 実行段の命令の第1・第2オペランドが，直前に1本目で完了した命令の結果か．
    // 結果であれば，確認段で読み出した値の代わりに，保持しておいたその結果を使う
    logic rs1_from_ex1_alu_r = 1'b0;
    logic rs2_from_ex1_alu_r = 1'b0;
    // 実行段の命令の第1・第2オペランドが，直前に2本目で完了した命令の結果か．
    // 結果であれば，確認段で読み出した値の代わりに，保持しておいたその結果を使う．
    // 1本目の結果を使う印と同時には立たない(同時実行した2命令の書き込み先は重ならないため)
    logic rs1_from_ex2_alu_r = 1'b0;
    logic rs2_from_ex2_alu_r = 1'b0;

    // 実行段の命令が使う第1・第2オペランドの値．実行段では確認段で読み出した値を直接参照せず，必ずこちらを使う
    register_t rs1_val;
    register_t rs2_val;
    assign rs1_val =
        // 1本目の直前の結果を受け取るなら，その値
        rs1_from_ex1_alu_r ? ex1_alu_result_r
        // 2本目の直前の結果を受け取るなら，その値
        : rs1_from_ex2_alu_r ? ex2_alu_result_r
        // それ以外は，確認段で読み出した値
        : rs1_val_r;
    // 第2オペランドも，第1オペランドと同じ順で選ぶ
    assign rs2_val =
        rs2_from_ex1_alu_r ? ex1_alu_result_r
        : rs2_from_ex2_alu_r ? ex2_alu_result_r
        : rs2_val_r;

    // ===== 実行段: 2本目のパイプライン =====
    // 2本目で実行中の命令(先頭と同時実行する2番目)と，その実行に使う値を保持する
    // 1本目と同じく，2本目に命令が入っていない間も，最後に実行した命令の値を書き換えずに保持する

    // 2本目のパイプラインに命令が入っているか．1本目に命令が入っている間しか立たない
    logic ex2_occupied = 1'b0;

    // 2本目の命令の内容と，確認段で読み出したオペランドの値
    machine_p::type_t ex2_m_type_r = '0;     // 命令タイプ
    machine_p::func_t ex2_func_r = '0;       // 命令の細分類(演算子)
    machine_p::addr_t ex2_rd_addr_r = '0;    // 書き込み先レジスタの番地
    machine_p::imm_t ex2_imm_r = '0;         // イミディエイトデータ(使用可否のフラグを含む)
    register_t ex2_rs1_val_r = '0;           // 第1オペランドの読み出し値
    register_t ex2_rs2_val_r = '0;           // 第2オペランドの読み出し値

    // 2本目の命令の第1・第2オペランドが，直前に1本目で完了した命令の結果か．
    // 結果であれば，確認段で読み出した値の代わりに，保持しておいたその結果を使う
    logic ex2_rs1_from_ex1_alu_r = 1'b0;
    logic ex2_rs2_from_ex1_alu_r = 1'b0;
    // 2本目の命令の第1・第2オペランドが，直前に2本目で完了した命令の結果か．
    // 結果であれば，確認段で読み出した値の代わりに，保持しておいたその結果を使う
    logic ex2_rs1_from_ex2_alu_r = 1'b0;
    logic ex2_rs2_from_ex2_alu_r = 1'b0;

    // 2本目の命令が使う第1・第2オペランドの値．確認段で読み出した値を直接参照せず，必ずこちらを使う
    register_t ex2_rs1_val;
    register_t ex2_rs2_val;
    assign ex2_rs1_val =
        // 1本目の直前の結果を受け取るなら，その値
        ex2_rs1_from_ex1_alu_r ? ex1_alu_result_r
        // 2本目の直前の結果を受け取るなら，その値
        : ex2_rs1_from_ex2_alu_r ? ex2_alu_result_r
        // それ以外は，確認段で読み出した値
        : ex2_rs1_val_r;
    // 第2オペランドも，第1オペランドと同じ順で選ぶ
    assign ex2_rs2_val =
        ex2_rs2_from_ex1_alu_r ? ex1_alu_result_r
        : ex2_rs2_from_ex2_alu_r ? ex2_alu_result_r
        : ex2_rs2_val_r;

    // ===== メモリ・割り算回路とのハンドシェイク状態 =====
    // それぞれの命令の実行が複数サイクルにまたがる間，どこまで進んだかを保持する

    util_p::state_enum ram_read_state = IDLE;  // メモリ読み込み(RM・RMR)とRETの実行状態
    util_p::state_enum ram_write_state = IDLE; // メモリ書き込み(WM・WMR)とCALLの実行状態
    util_p::state_enum mul_state = IDLE;       // 掛け算(MUL)の実行状態
    util_p::state_enum div_state = IDLE;       // 割り算(DIV/DIVU)の実行状態

    // ユーザーモードでメモリを読み書きする命令の，番地の変換結果を控えるレジスタ．
    // 領域の大きさとの比較を経てメモリへの要求を出す経路は1クロックに収まらないため，ユーザーモードでは
    // 要求を出す前のサイクルに範囲内かとメインメモリ上の番地を控え，次のサイクルに控えた値で要求を出す．
    // カーネルモードは番地を変換しないため，控えずに同じサイクルに要求を出す
    util_p::bool_t       user_mem_translated = 1'b0;   // 実行中の命令の変換結果を控えたか
    util_p::bool_t       user_mem_in_range_r = 1'b0;   // 控えた，領域の中の番地が範囲内か
    ram_p::address_bus_t user_mem_ram_address_r = '0;  // 控えた，メインメモリ上の番地

    // メモリへ書き込みを要求した，命令から見た番地．ユーザーモードでは領域の中の番地になり，メインメモリ上の番地とは異なる．
    // 範囲内の番地しか要求しないため，アドレスバス幅に収まる(ユーザーモードでも，領域の中の番地はメインメモリ上の番地以下である)
    ram_p::address_bus_t ram_write_requested_address = '0;

    // 掛け算の結果．確定まで1サイクル待つため，サイクルをまたいで値を保持できない
    // 組み合わせ回路(write_value)ではなく，この専用レジスタへ格納する
    register_t mul_result_r = '0;

    // 実行中の割り算命令が応答を待つ除算IPの出力．DIVは符号あり，DIVUは符号なしの除算IPから受け取り，
    // 割り算以外の命令では応答が届かない扱い(tvalid・tdataとも0)にする．
    // 2つのIPのtdataをORでまとめないのは，使わない側のIPも前回の除算結果を出し続けているため
    logic        div_result_tvalid;
    logic [63:0] div_result_tdata;
    assign div_result_tvalid = (func_r == DIV)  ? div_dout_tvalid
                             : (func_r == DIVU) ? divu_dout_tvalid
                             : 1'b0;
    assign div_result_tdata  = (func_r == DIV)  ? div_dout_tdata
                             : (func_r == DIVU) ? divu_dout_tdata
                             : '0;

    // ===== タイマー割り込みの保留 =====
    // 割り込みが保留中かを，メインの順序回路の「タイマー」と，割り込みハンドラへ飛ぶ処理で更新する(タイマーがいつ割り込みを保留中にし，いつ取り消すかは，ファイル冒頭の命令パイプライン処理の概要の「割り込み」を参照)．
    // 保留中の割り込みは1つまでで，割り込みハンドラへ飛ぶ前にタイマーがもう一度割り込み周期に達しても増えない

    logic interrupt_pending = 1'b0;  // 割り込みが保留中か

    // ===== 取得段: メインメモリからの命令の取得(組み合わせ回路) =====
    // メインメモリから命令を取得するのは，ユーザーモードだけである(カーネルモードではROMからだけ取得する)

    // 取得用のプログラムカウンタが指す命令の領域の中の番地(プログラムカウンタ × 8)
    register_t fetch_user_address;
    assign fetch_user_address = fetch_pc << 3;

    // ユーザーモードで，取得用のプログラムカウンタが指す命令を，メインメモリの領域から取得できるか
    util_p::bool_t fetch_pc_in_region;
    // 取得用のプログラムカウンタが指す命令の，下位ワード(イミディエイトデータ)・上位ワード(命令語)のメインメモリ上の番地
    ram_p::address_bus_t fetch_lower_address;
    ram_p::address_bus_t fetch_upper_address;
    // assignではなくalways_combで求めるのは，user_address_in_range()・user_ram_address()が引数以外に読む値の変化でも求め直させるため
    always_comb begin
        // 取得できるかを判定する
        fetch_pc_in_region =
            // ユーザーモードである
            !kernel_mode
            // かつ，8を掛けてもあふれないプログラムカウンタである
            // (あふれた番地を範囲内の番地と取り違えないため)
            && fetch_pc[31:29] == '0
            // かつ，その命令の領域の中の番地が範囲内である
            // (領域の大きさは8の倍数のため，命令の先頭が範囲内なら8バイト全体が範囲内に収まる)
            && user_address_in_range(fetch_user_address);
        // 下位ワードの番地は，命令の領域の中の番地に対応するメインメモリ上の番地
        fetch_lower_address = user_ram_address(fetch_user_address);
        // 上位ワードの番地は下位ワードの4バイト後．下位ワードの番地は8の倍数(下位3ビットが0)のため，4を表すビットを立てるだけでよい．
        // 下位ワードの番地が8の倍数になるのは，領域の先頭の番地と，領域の中の番地(プログラムカウンタ × 8)がどちらも8の倍数のため
        fetch_upper_address = fetch_lower_address | ram_p::address_bus_t'(4);
    end

    // メインメモリから読み出した命令の下位ワード(イミディエイトデータ)．上位ワードが届くまで控えておく
    register_t ram_fetch_lower_r = '0;

    // 取得用のプログラムカウンタが指す命令をROMから取得せず，パイプラインが空になったか
    logic pipeline_drained;
    assign pipeline_drained =
        // 取得用のプログラムカウンタが指す命令をROMから取得しない(ROMへ番地を出さない)
        !fetch_from_rom
        // ROMから結果を待っている命令がない
        && !rom_arrived
        // 命令キュー(確認段を含む)に命令がない
        && queue_count == 0
        // 実行段に命令がない
        && !ex_occupied
        // メインメモリから命令を読み出している最中でない
        && !fetching_from_ram;

    // このサイクルにメインメモリから命令が届いたか(上位ワードが届き，命令が揃ったか)
    logic ram_arrived;
    assign ram_arrived = fetching_from_ram && ram_read.ready && fetching_upper_word;

    // ===== 取得段: 割り込みハンドラへ飛ぶかの判定(組み合わせ回路) =====

    util_p::bool_t interrupt_jump;  // このサイクルに割り込みハンドラへ飛ぶか
    assign interrupt_jump =
        // ユーザーモードである
        !kernel_mode
        // かつ，割り込み周期が0以外である(0にするとタイマー割り込みを止めるため，0にする前に保留中になった割り込みでも飛ばない)
        && register[TINTERVAL_ADDR] != '0
        // かつ，パイプラインが空になり，次の命令の取得を始める時点である(前の命令はすべて完了し，次の命令はまだ取得していない)
        && pipeline_drained
        // かつ，割り込みが保留中である
        && interrupt_pending;

    // ===== 取り込み段: 命令キューへ取り込む命令(組み合わせ回路) =====
    // ROMとメインメモリのどちらかから届いた命令を取り込む(同じサイクルに両方から届くことはない)．
    // 1サイクルに取り込む命令は最大2つで，プログラム上で先に実行する方を1つ目，その次を2つ目と呼ぶ．
    // 2つ取り込むのは，ROMから組の2命令とも使う場合だけである

    // このサイクルに命令キューへ取り込む命令数(0〜2)
    logic [1:0] push_num;
    assign push_num =
        // ROMから届いていれば，ROMから届いた命令のうち使う命令数
        rom_arrived ? rom_arrived_num
        // それ以外は，メインメモリから届いていれば1命令(メインメモリからは1命令ずつ届く)
        : 2'(ram_arrived);

    // ROMから届いた組の2命令をそれぞれデコードする．ROMから命令が届かないサイクルのデコード結果は意味を持たない
    command_if command_arrived1();
    assign command_arrived1.machine = rom_read1.machine;
    decoder_sv decoder_sv_arrived1(
        .command(command_arrived1)
    );
    command_if command_arrived2();
    assign command_arrived2.machine = rom_read2.machine;
    decoder_sv decoder_sv_arrived2(
        .command(command_arrived2)
    );

    // デコードした命令が，即値のジャンプ(飛び先をイミディエイトデータで指定したJMP・CALL)か
    function automatic util_p::bool_t is_immediate_jump(
        machine_p::type_t m_type,
        machine_p::func_t func,
        machine_p::imm_t  imm
    );
        is_immediate_jump =
            // ジャンプ系のJMPかCALLである
            m_type == J_TYPE && (func == JMP || func == CALL)
            // かつ，飛び先をイミディエイトデータで指定している
            && imm[32];
    endfunction

    // ROMから届いた組の偶数番地・奇数番地の命令が，先行取得する即値のジャンプか．
    // 先行取得するなら，次のサイクルから飛び先を取得する．
    // メインメモリから届いた即値のジャンプは先行取得せず，実行段で取得し直す．
    // メインメモリの命令は，パイプラインが空になるのを待ち，読み出しも2回に分けるため，1命令に多くのサイクルがかかる．
    // このため先行取得で数サイクル減らしても効果が小さく，1命令ずつ取得する処理を変える手間に見合わない
    logic early_jump_even;
    logic early_jump_odd;
    assign early_jump_even =
        // ROMから組の2命令とも使う(奇数番地の命令だけを使う場合，偶数番地の命令は飛び先の手前の命令で，実行しない)
        rom_arrived && !rom_arrived_pc[0]
        // かつ，命令を置ける番地から取得できた
        && rom_read1.valid
        // かつ，即値のジャンプである
        && is_immediate_jump(command_arrived1.m_type, command_arrived1.func, command_arrived1.imm);
    assign early_jump_odd =
        // ROMから命令が届いた(奇数番地の命令は，組の2命令とも使う場合も奇数番地の命令だけを使う場合も使う)
        rom_arrived
        // かつ，命令を置ける番地から取得できた
        && rom_read2.valid
        // かつ，即値のジャンプである
        && is_immediate_jump(command_arrived2.m_type, command_arrived2.func, command_arrived2.imm);
    // このサイクルにROMから届いた命令のどちらかで先行取得するか
    logic push_early_jump;
    assign push_early_jump = early_jump_even || early_jump_odd;
    // 先行取得する飛び先
    register_t early_jump_target;
    assign early_jump_target =
        // 偶数番地の命令で先行取得するなら，その飛び先．組の2命令とも即値のジャンプでも，
        // 奇数番地の命令は偶数番地の命令で飛び越えて実行しないため，こちらを優先する
        early_jump_even ? command_arrived1.imm[31:0]
        // それ以外は，奇数番地の命令の飛び先
        : command_arrived2.imm[31:0];

    // 1つ目に取り込む命令の機械語・プログラムカウンタ・命令を置ける番地から取得できたか・先行取得した即値のジャンプか
    machine_p::machine_t push_instruction1;
    register_t           push_pc1;
    logic                push_pc_valid1;
    logic                push_early_jump1;
    // 機械語
    assign push_instruction1 =
        // メインメモリから届いた命令なら，届いた上位ワードと控えておいた下位ワード
        !rom_arrived        ? {ram_read.data, ram_fetch_lower_r}
        // ROMから組のうち奇数番地の命令だけを使うなら，奇数番地を読む読み出しポートが返す機械語
        : rom_arrived_pc[0] ? rom_read2.machine
        // ROMから組の2命令とも使うなら，偶数番地を読む読み出しポートが返す機械語
        : rom_read1.machine;
    // プログラムカウンタ
    assign push_pc1 =
        // ROMから届いた命令なら，番地を出したときに控えた番地
        rom_arrived ? rom_arrived_pc
        // メインメモリから届いた命令なら，取得用のプログラムカウンタ
        : fetch_pc;
    // 命令を置ける番地から取得できたか(どちらからも取得できない番地は，パイプラインが空になってから取得段で例外として検出する)
    assign push_pc_valid1 =
        // メインメモリから届いた命令なら，常に取得できたものとする
        // (メインメモリから取得できる番地でしか取得しないため)
        !rom_arrived        ? 1'b1
        // ROMから届いた命令は，読み出しポートが命令とともに返すvalid(番地がROMに格納された命令数の範囲内か)を使う．
        // ROMへ渡せる幅に収まるかは確かめない(収まる番地しかROMへ出さないため)．
        // 組のうち奇数番地の命令だけを使うなら，奇数番地を読む読み出しポートのvalid
        : rom_arrived_pc[0] ? rom_read2.valid
        // 組の2命令とも使うなら，偶数番地を読む読み出しポートのvalid
        : rom_read1.valid;
    // 先行取得した即値のジャンプか
    assign push_early_jump1 =
        // ROMから組のうち奇数番地の命令だけを使うなら，奇数番地の命令についての判定
        rom_arrived_pc[0] ? early_jump_odd
        // それ以外は，偶数番地の命令についての判定(メインメモリから届いた命令では偽になる)
        : early_jump_even;

    // 2つ目に取り込む命令の機械語・プログラムカウンタ・命令を置ける番地から取得できたか・先行取得した即値のジャンプか・読み飛ばすか．
    // 2つ目を取り込むのはROMから組の2命令とも使う場合だけのため，常に組の奇数番地の命令になる
    machine_p::machine_t push_instruction2;
    register_t           push_pc2;
    logic                push_pc_valid2;
    logic                push_early_jump2;
    logic                push_skip2;
    // 機械語は，組の奇数番地を読む読み出しポートが返す機械語
    assign push_instruction2 = rom_read2.machine;
    // 組の偶数番地の最下位ビットを1にした番地
    assign push_pc2          = {rom_arrived_pc[31:1], 1'b1};
    // 取得できたかは，組の奇数番地を読む読み出しポートが命令とともに返すvalid
    assign push_pc_valid2    = rom_read2.valid;
    // 先行取得した即値のジャンプかは，奇数番地の命令についての判定
    assign push_early_jump2  = early_jump_odd;
    // 1つ目が先行取得する即値のジャンプなら，2つ目は飛び越えて実行しないため読み飛ばす．
    // 取り込む命令数を変えて取り込まないようにしないのは，ROMの出力のデコード結果から命令キューの全段の
    // 取り込み位置までの経路ができ，1クロックに収まりにくくなるため．
    // 読み飛ばしは確認段で1サイクルを使うが，先行取得した飛び先が届くまでの空き時間に重なるため，多くの場合は所要サイクル数が増えない．
    // 命令キューに命令が溜まっている場合(前の命令が割り算などで実行段に留まっている場合)は，飛び先の実行が1サイクル遅れる
    assign push_skip2        = early_jump_even;

    // ===== 取り込み段: 命令キューの次の値(組み合わせ回路) =====
    // 命令キューの次の状態(各位置の命令と命令数．以下，次の値と書く)を求める．次の値は，次のクロックで命令キューへ書き込む．
    // 次の値は，確認段の命令を実行段へ渡す場合と渡さない場合のそれぞれについて，命令キューの値と取り込む命令だけから求めておく．
    // 命令キューへは，渡す場合と渡さない場合のどちらでも，取り込み段の順序回路で毎サイクル次の値を書き込む．
    // 実行段へ渡すかの判定(実行段の完了待ちを含む)は，書き込む直前に，どちらの次の値を書き込むか選ぶのにだけ使う．
    // 実行段へ渡すかの判定で命令キューから取り除く命令数(実行段へ渡す命令と読み飛ばす命令の数)を決めてから
    // 次の値を求めないのは，その判定から取り除く命令数・取り込む位置の比較を経て
    // 命令キューの全位置の取り込み可否に至る経路ができ，1クロックに収まらないため

    // 命令キューを構成する各変数に対応する次の値．命令キューの変数は今のサイクルの状態を保持する順序回路で，
    // 次の値はそこへ書き込む値を組み合わせ回路で求めたものである．渡す場合と渡さない場合の2通りを持つため，
    // 命令キューとは別に宣言する．
    // 1つ目の添字は，今のサイクルに確認段の命令を実行段へ渡すかを表す．
    // 添字0: 渡さない場合(実行段が空くのを待つ間など．先頭は命令キューに残り，後のサイクルに渡す．
    //        読み飛ばす先頭は，渡さずに取り除く)
    // 添字1: 渡す場合(同時実行するなら先頭と2番目の2命令，それ以外は先頭の1命令を渡して取り除く)
    machine_p::machine_t queue_instruction_next[2][QUEUE_DEPTH];  // 命令キューの機械語
    register_t           queue_pc_next[2][QUEUE_DEPTH];           // 命令キューの命令のプログラムカウンタ
    logic                queue_pc_valid_next[2][QUEUE_DEPTH];     // 命令を置ける番地から取得できたか
    logic                queue_early_jump_next[2][QUEUE_DEPTH];   // 先行取得した即値のジャンプか
    logic                queue_skip_next[2][QUEUE_DEPTH];         // 実行せずに読み飛ばすか
    logic [$clog2(QUEUE_DEPTH + 1)-1:0] queue_count_next[2];      // 命令キューに入っている命令数

    always_comb begin
        for (int d = 0; d < 2; d++) begin
            int pop_num;  // 先頭から取り除く命令数(0〜2)
            pop_num =
                // 実行段へ渡すなら，同時実行する場合は2命令，それ以外は先頭の1命令
                (d == 1)     ? (check_pair ? 2 : 1)
                // 実行段へ渡さない場合は，読み飛ばすなら先頭の1命令，それ以外は取り除かない
                : check_skip ? 1
                : 0;

            // 命令キューの位置ごとの次の値は，前へ詰めた後の末尾とその次の位置なら取り込んだ1つ目・2つ目の命令とし，
            // それ以外の位置なら，取り除いた命令数ぶん後ろの命令を前へ詰めた値とする．
            // 2つ目を入れる位置は，ROMへ番地を出すかを決めるときに2命令ぶんの空きを確かめているため，命令キューに収まる
            for (int i = 0; i < QUEUE_DEPTH; i++) begin
                // 既定値は今の値を保持する
                queue_instruction_next[d][i] = queue_instruction[i];
                queue_pc_next[d][i]          = queue_pc[i];
                queue_pc_valid_next[d][i]    = queue_pc_valid[i];
                queue_early_jump_next[d][i]  = queue_early_jump[i];
                queue_skip_next[d][i]        = queue_skip[i];
                // 1つ目に取り込む命令を入れる位置
                if (push_num >= 1 && i == queue_count - pop_num) begin
                    queue_instruction_next[d][i] = push_instruction1;
                    queue_pc_next[d][i]          = push_pc1;
                    queue_pc_valid_next[d][i]    = push_pc_valid1;
                    queue_early_jump_next[d][i]  = push_early_jump1;
                    queue_skip_next[d][i]        = 1'b0;
                end
                // 2つ目に取り込む命令を入れる位置
                else if (push_num == 2 && i == queue_count - pop_num + 1) begin
                    queue_instruction_next[d][i] = push_instruction2;
                    queue_pc_next[d][i]          = push_pc2;
                    queue_pc_valid_next[d][i]    = push_pc_valid2;
                    queue_early_jump_next[d][i]  = push_early_jump2;
                    queue_skip_next[d][i]        = push_skip2;
                end
                // 命令を取り除くなら，取り除いた命令数ぶん後ろの命令を詰める
                else if (pop_num != 0 && i + pop_num < QUEUE_DEPTH) begin
                    queue_instruction_next[d][i] = queue_instruction[i + pop_num];
                    queue_pc_next[d][i]          = queue_pc[i + pop_num];
                    queue_pc_valid_next[d][i]    = queue_pc_valid[i + pop_num];
                    queue_early_jump_next[d][i]  = queue_early_jump[i + pop_num];
                    queue_skip_next[d][i]        = queue_skip[i + pop_num];
                end
            end

            // 命令数は，入れた数と取り除いた数で更新する
            queue_count_next[d] = queue_count + push_num - pop_num;
        end
    end

    // ===== 分岐・ジャンプ先・次番地の算出(組み合わせ回路) =====
    // 実行段に命令がある間(ex_occupiedが1の間)のみ意味を持つ(それ以外では直前に実行した命令の値が残っている)

    // 分岐命令の比較に使う，rs1とrs2の一致・大小関係．符号あり・符号なしのすべての比較方法で共有する
    logic rs_equal;            // rs1とrs2が一致するか
    logic rs_less_unsigned;    // 符号なし整数としてrs1がrs2より小さいか
    logic rs_less_signed;      // 符号あり整数としてrs1がrs2より小さいか
    assign rs_equal         = (rs1_val == rs2_val);
    assign rs_less_unsigned = (rs1_val <  rs2_val);
    // 符号ビットが異なれば負である側が小さく，同じなら符号なし整数としての大小と一致する．
    // $signedで別に比較しないのは，符号あり・符号なしで32ビットの大小比較器を2つ持つことになり回路規模が増えるため
    assign rs_less_signed   = (rs1_val[31] != rs2_val[31]) ? rs1_val[31] : rs_less_unsigned;

    // 分岐命令の比較結果がtrueかどうか(定義されていない比較方法はfalseとして扱う)
    logic is_branch_taken;
    assign is_branch_taken = (command.m_type == F_TYPE)
        && ((func_r == EQ   &&  rs_equal)
         || (func_r == NE   && !rs_equal)
         || (func_r == LT   &&  rs_less_signed)
         || (func_r == GT   && !rs_less_signed && !rs_equal)
         || (func_r == ELT  &&  (rs_less_signed || rs_equal))
         || (func_r == EGT  && !rs_less_signed)
         || (func_r == LTU  &&  rs_less_unsigned)
         || (func_r == GTU  && !rs_less_unsigned && !rs_equal)
         || (func_r == ELTU &&  (rs_less_unsigned || rs_equal))
         || (func_r == EGTU && !rs_less_unsigned));

    // 飛び先を指定してプログラムカウンタを書き換える命令かどうか(定義されていない命令コードはfalseとして扱う)
    logic is_jumping;
    assign is_jumping = (command.m_type == J_TYPE)
        && (func_r == JMP || func_r == CALL || func_r == RET || func_r == SYSCALL || func_r == SYSRET);

    // 移動する命令の飛び先．
    // システムコール(SYSCALL)と，カーネルモードからの復帰(SYSRET)の飛び先は，オペランドではなく決まったレジスタから，実行段に入ってから読む．
    // 前の命令がそのレジスタへ書き込む値は，実行段に入るまでにレジスタへ書き込まれているか，2本目の結果として書き込みを待っている．
    // このため，2本目の結果を含めたレジスタの値を読めば最新の値になる．
    // assignではなくalways_combで求めるのは，register_value()が引数以外に読む値の変化でも求め直させるため
    register_t jump_target;
    always_comb begin
        jump_target =
            // 関数リターンは，メモリ上のスタックから読み出した戻り先(読み出しが完了したサイクルにのみ有効)
            (func_r == RET)       ? ram_read.data
            // システムコールは，システムコールハンドラの番地
            : (func_r == SYSCALL) ? register_value(KENTRY_ADDR)
            // カーネルモードからの復帰は，カーネルモードからの戻り先
            : (func_r == SYSRET)  ? register_value(KRET_ADDR)
            // それ以外で即値を使う命令は，イミディエイトデータで指定された番地
            : imm_r[32]           ? imm_r[31:0]
            // それ以外は，レジスタで指定された番地
            : rs1_val;
    end

    // CALL・RETが戻り先を積み下ろす番地を求めるのに使う，スタックポインタの値．
    // 直前に同時実行した2本目の命令の結果をこのサイクルにスタックポインタへ書き込むならその結果を使う．
    // それ以外はレジスタの値を使う．
    // assignではなくalways_combで求めるのは，register_value()が引数以外に読む値の変化でも求め直させるため
    register_t stack_pointer;
    always_comb begin
        stack_pointer = register_value(SP_ADDR);
    end

    // メモリ系の命令と，戻り先を積み下ろすCALL・RETがアクセスする，命令から見た番地(アドレスバス幅へ切り詰める前の値)．
    // ユーザーモードでは領域の中の番地，カーネルモードではメインメモリの番地そのものになる．
    // funcの値は命令タイプごとに割り当てられ，異なる命令タイプで同じ値が現れるため，命令タイプとあわせて判定する
    register_t mem_address;
    assign mem_address = (command.m_type == J_TYPE && func_r == CALL)                   ? stack_pointer - 4         // 戻り先を積むスタックポインタの1ワード下
                       : (command.m_type == J_TYPE && func_r == RET)                    ? stack_pointer             // 戻り先を下ろすスタックポインタが指す番地
                       : (command.m_type == M_TYPE && (func_r == RMR || func_r == WMR)) ? rs1_val + imm_r[31:0]     // rs1にイミディエイトデータを足した番地(32ビットで折り返す)
                       : imm_r[32]                                                      ? imm_r[31:0]               // イミディエイトデータで指定された番地
                       : rs1_val;                                                                                   // rs1で指定された番地

    // mem_addressが読み書きしてよい範囲に収まっているか．動作状態と命令の種類に応じて，次の範囲とする
    // - カーネルモードのJ系(CALL・RET): カーネル用の範囲．
    //   CALL・RETが読み書きするのは戻り先を積み下ろしするスタックで，スタックはカーネル用の範囲に置く．
    //   空のスタックでのRETを停止させ，CALLがカーネル用の範囲の外に置くユーザーモードのプログラムの領域を書き換えないようにするため，カーネル用の範囲に限る．
    //   カーネル用の範囲の大きさは2のべき乗のため，範囲に収まるかはビット幅で判定できる
    // - カーネルモードのM系: メモリ全体
    // - ユーザーモード: 命令の種類によらず，領域(スタックも領域の中に置く)．
    //   前のサイクルにmem_addressから判定して控えた結果を使う(控える処理は，ユーザーモードで変換結果を控えるタスクを参照)
    util_p::bool_t mem_address_in_range;
    assign mem_address_in_range =
        // カーネルモードなら，命令の種類に応じた範囲に収まるか
        kernel_mode ? (
            // J系なら，カーネル用の範囲に収まるか
            (command.m_type == J_TYPE) ? util_p::is_within_bit_width(mem_address, $clog2(KERNEL_MEMORY_SIZE))
            // M系なら，メモリ全体に収まるか
            : util_p::is_within_bit_width(mem_address, $bits(ram_p::address_bus_t)))
        // ユーザーモードなら，控えた判定の結果
        : user_mem_in_range_r;

    // mem_addressに対応する，メインメモリ上の番地
    ram_p::address_bus_t mem_ram_address;
    assign mem_ram_address =
        // カーネルモードなら，命令から見た番地そのもの
        kernel_mode ? ram_p::address_bus_t'(mem_address)
        // ユーザーモードなら，前のサイクルに控えた番地
        : user_mem_ram_address_r;

    // 分岐・ジャンプを行わない命令の次の番地(現在の番地の直後)．オペランドの値に依存せず
    // プログラムカウンタだけから求まる
    register_t sequential_pc;
    assign sequential_pc = ex_pc + 1;

    // 1本目のパイプラインの命令の次に実行する命令の番地．参照してよいのは，実行段に命令があり，2本目のパイプラインに命令がない間だけ．
    // 実行段に命令がない間は，命令タイプと，比較と飛び先の指定に使う値が直前に実行した命令のものが残っているだけで，結果に意味がない．
    // 2本目に命令がある間は，次に実行するのは2本目の命令の次の番地になる．
    // この値は飛び先へ進む命令の行き先に使う．飛び先へ進む命令は同時実行しないため，2本目に命令がある間には使わない
    register_t next_pc;
    assign next_pc = is_branch_taken ? branch_target_r                  // 比較結果がtrueの分岐は指定されたぶん離れた番地へ
                   : is_jumping      ? jump_target                      // 移動する命令は指定された飛び先へ
                   : sequential_pc;                                     // それ以外は次の番地へ進む

    // ===== 1サイクルで完了する命令の結果の算出(組み合わせ回路) =====
    // 実行段に命令がある間(ex_occupiedが1の間)のみ意味を持つ．ここでは結果を求めるだけで，レジスタへ書き込むかどうかは
    // メインの順序回路が，例外を検出したかは「例外の検出」の組み合わせ回路が判定する

    // 1サイクルでレジスタへの書き込みまで完了する命令の結果を求める．それ以外の命令では0になり使われない．
    // 1本目・2本目のパイプラインで共通に使う
    function automatic register_t one_cycle_result(
        machine_p::type_t m_type,
        machine_p::func_t func,
        machine_p::imm_t  imm,
        register_t        rs1,   // 第1オペランドの値
        register_t        rs2    // 第2オペランドの値
    );
        // シフト系のシフト量(イミディエイトデータまたはrs2の32ビット全体を符号なし整数とみなした値)を，2つに分けて求める
        // シフト量が32以上か．上位27ビットのいずれかが1なら32以上になる
        logic shift_overflow;
        // シフト量の下位5bit(0〜31)．32未満のシフトはこれだけで決まる
        logic [4:0] shift_amount;
        shift_overflow = imm[32] ? (imm[31:5] != '0) : (rs2[31:5] != '0);
        shift_amount = imm[32] ? imm[4:0] : rs2[4:0];

        one_cycle_result = '0;

        unique case (m_type)
            // 演算系
            P_TYPE: begin
                unique case (func)
                    AND: begin
                        one_cycle_result = rs1 & rs2;
                    end
                    OR: begin
                        one_cycle_result = rs1 | rs2;
                    end
                    XOR: begin
                        one_cycle_result = rs1 ^ rs2;
                    end
                    NOT: begin
                        one_cycle_result = ~rs1;
                    end
                    NAND: begin
                        one_cycle_result = ~(rs1 & rs2);
                    end
                    ADD: begin
                        one_cycle_result = rs1 + rs2;
                    end
                    SUB: begin
                        one_cycle_result = rs1 - rs2;
                    end
                    // 掛け算・割り算は結果の確定に複数サイクルかかるため，順序回路側で求める
                    MUL, DIV, DIVU: begin
                    end
                    // 不正なfunc．確認段で例外として検出し，実行段へ渡さないため来ない
                    default: begin
                    end
                endcase
            end

            // シフト系．シフト量が32以上なら，全ビットがあふれた結果にする
            S_TYPE: begin
                unique case (func)
                    // 左シフト・論理右シフトは，シフト量が32以上なら空いたビットを埋める0だけが残る
                    SLL: begin
                        one_cycle_result = shift_overflow ? '0 : rs1 << shift_amount;
                    end
                    SRL: begin
                        one_cycle_result = shift_overflow ? '0 : rs1 >> shift_amount;
                    end
                    SLA: begin
                        one_cycle_result = shift_overflow ? '0 : rs1 <<< shift_amount;
                    end
                    // 算術右シフトは，シフト量が32以上なら空いたビットを埋める符号ビットだけが残る．
                    // シフトは$unsignedで囲んで単独で評価させる(囲まないと，条件演算子のもう一方が符号なしのため
                    // 式全体が符号なしとして評価され，>>>が論理シフトになる)
                    SRA: begin
                        one_cycle_result = shift_overflow ? {32{rs1[31]}} : $unsigned($signed(rs1) >>> shift_amount);
                    end
                    // 不正なfunc．確認段で例外として検出し，実行段へ渡さないため来ない
                    default: begin
                    end
                endcase
            end

            // 代入系．マスクは未実装のため参照せず，常にrdの全バイトへ書き込む
            A_TYPE: begin
                unique case (func)
                    MOV: begin
                        one_cycle_result = imm[32] ? imm[31:0] : rs1;
                    end
                    // 不正なfunc．確認段で例外として検出し，実行段へ渡さないため来ない
                    default: begin
                    end
                endcase
            end

            // 残りの命令タイプは，1サイクルで確定する書き込み値を持たない(応答を待つ命令の
            // 読み出し結果は，下の実行段の完了判定で求める)
            default: begin
            end
        endcase
    endfunction

    // 1本目のパイプラインの命令の，1サイクルで求めた結果
    register_t write_value;
    assign write_value = one_cycle_result(command.m_type, func_r, imm_r, rs1_val, rs2_val);
    // 2本目のパイプラインの命令の結果．2本目の命令は単純な演算に限るため，常にこの関数で求まる
    register_t ex2_write_value;
    assign ex2_write_value = one_cycle_result(ex2_m_type_r, ex2_func_r, ex2_imm_r, ex2_rs1_val, ex2_rs2_val);

    // ===== 実行段の完了判定(組み合わせ回路) =====
    // 実行段の命令がこのサイクルに完了するかと，完了するときにレジスタへ書き込む内容を求める．
    // 応答を待つ命令は，下の順序回路が要求を出し，ここでは応答が返ったかどうかだけを見る

    // 実行段の命令がこのサイクルに完了するか
    logic ex_completes;
    // 完了する命令が，1サイクルで求めた結果(write_value)をrd_addr_rへ書き込むか
    logic ex_alu_write;
    // 完了する命令が，複数サイクルかけて得た結果を書き込むか．書き込み先と値の組
    logic             late_write_valid;
    machine_p::addr_t late_write_addr;
    register_t        late_write_value;
    // 割り算が余りを書き込むか．書き込み先と値の組
    logic             remainder_write_valid;
    machine_p::addr_t remainder_write_addr;
    register_t        remainder_write_value;

    always_comb begin
        // 既定値として「完了せず何も書き込まない」を全ての出力に与え，下の場合分けで該当する命令だけが上書きする
        // (場合分けで代入しない経路があると，前の値を保持するラッチが作られるため)
        ex_completes          = 1'b0;
        ex_alu_write          = 1'b0;
        late_write_valid      = 1'b0;
        late_write_addr       = rd_addr_r;               // 書き込む命令が共通して使う書き込み先を既定値にし，場合分けでの代入を減らす
        late_write_value      = '0;
        remainder_write_valid = 1'b0;
        // 余りの書き込み先は，番地の上限以下であることを確認段で確かめているため，下位6ビットで表せる
        remainder_write_addr  = imm_r[5:0];              // 余りを書き込む唯一の命令である割り算が使う書き込み先
        remainder_write_value = div_result_tdata[31:0];  // 同じく割り算が使う，除算IPが返す余り

        // 定義されていないfuncの命令は確認段で例外として検出し，実行段へ渡さないため，ここではどの命令タイプでも定義済みのfuncだけを扱う
        if (ex_occupied) begin
            unique case (command.m_type)
                // 処理を実行しない
                N_TYPE: begin
                    ex_completes = 1'b1;
                end

                // 演算系
                P_TYPE: begin
                    unique case (func_r)
                        // 1サイクルで完了する演算は，求めた結果を書き込む
                        AND, OR, XOR, NOT, NAND, ADD, SUB: begin
                            ex_completes = 1'b1;
                            ex_alu_write = 1'b1;
                        end
                        // 掛け算は，結果が確定したら書き込む
                        MUL: begin
                            ex_completes     = (mul_state == RESPONSE);
                            late_write_valid = (mul_state == RESPONSE);
                            late_write_value = mul_result_r;
                        end
                        // 割り算は，除算IPから結果が届いたら商を書き込み，imm[32]=1なら余りもimm[5:0]の番地へ書き込む
                        DIV, DIVU: begin
                            ex_completes          = (div_state == RESPONSE) && div_result_tvalid;
                            late_write_valid      = (div_state == RESPONSE) && div_result_tvalid;
                            late_write_value      = div_result_tdata[63:32];
                            remainder_write_valid = (div_state == RESPONSE) && div_result_tvalid && imm_r[32];
                        end
                        default: begin
                        end
                    endcase
                end

                // シフト系・代入系は，求めた結果を書き込む
                S_TYPE, A_TYPE: begin
                    ex_completes = 1'b1;
                    ex_alu_write = 1'b1;
                end

                // 分岐系は，比較結果を反映した番地へ進む
                F_TYPE: begin
                    ex_completes = 1'b1;
                end

                // ジャンプ系
                J_TYPE: begin
                    unique case (func_r)
                        // ジャンプは，指定された飛び先へ進む
                        JMP: begin
                            ex_completes = 1'b1;
                        end
                        // 関数呼び出しは，戻り先をスタックへ書き込み終えたら，スタックポインタを下げて飛び先へ進む
                        CALL: begin
                            // 戻り先の書き込みが終わったら完了する
                            ex_completes     = (ram_write_state == EXECUTE) && ram_write.ready;
                            // 完了と同時に，積んだ戻り先を指すようスタックポインタを下げる．
                            // 下げた値は，他の複数サイクル命令の結果と同じく確認段へ回す．
                            // 先行取得したCALLは後の命令を捨てないため，飛び先の先頭の命令が確認段でスタックポインタを読むことがある
                            late_write_valid = (ram_write_state == EXECUTE) && ram_write.ready;
                            late_write_addr  = SP_ADDR;
                            // 下げた値には，戻り先を書き込んだ命令から見た番地(書き込みの要求時に控えた番地)を使う．
                            // スタックポインタから4を引き直さないのは，減算器を経ず経路が短くなるため
                            late_write_value = register_t'(ram_write_requested_address);
                        end
                        // 関数リターンは，戻り先をスタックから読み出し終えたら戻り先へ進む
                        RET: begin
                            ex_completes = (ram_read_state == EXECUTE) && ram_read.ready;
                        end
                        // システムコールは，システムコールハンドラへ進む
                        SYSCALL: begin
                            ex_completes = 1'b1;
                        end
                        // カーネルモードからの復帰は，カーネルモードからの戻り先へ進む
                        SYSRET: begin
                            ex_completes = 1'b1;
                        end
                        default: begin
                        end
                    endcase
                end

                // メモリ系
                M_TYPE: begin
                    unique case (func_r)
                        // メモリ読み込みは，読み出しが完了したら読んだ値を書き込む
                        RM, RMR: begin
                            ex_completes     = (ram_read_state == EXECUTE) && ram_read.ready;
                            late_write_valid = (ram_read_state == EXECUTE) && ram_read.ready;
                            late_write_value = ram_read.data;
                        end
                        // メモリ書き込みは，書き込みが完了したら次の命令へ進む
                        WM, WMR: begin
                            ex_completes = (ram_write_state == EXECUTE) && ram_write.ready;
                        end
                        default: begin
                        end
                    endcase
                end

                default: begin
                end
            endcase
        end
    end

    // 実行段の命令の完了時に，それより後に取得していた命令を捨てて飛び先から取得し直すか
    logic ex_redirects;
    assign ex_redirects =
        // 実行段の命令がこのサイクルに完了する(CALL・RETは完了するまで飛び先が確定しないため)
        ex_completes
        // かつ，分岐が成立したか，届いた時点で飛び先から取得し始めていないジャンプ系の命令である．
        // ジャンプ系は飛び先が次の番地でも捨てる(一致を確かめる比較を経路に加えないため)
        && (is_branch_taken || (is_jumping && !ex_early_jump));

    // 2本目のパイプラインの命令が，このサイクルに完了し結果を求めるか．
    // 2本目に命令が入っていれば，1本目の命令と同じサイクルに完了する(理由はファイル冒頭の命令パイプライン処理の概要の「2本目の命令の完了」を参照)
    logic ex2_completes;
    assign ex2_completes = ex2_occupied && ex_completes;

    // 書き込みに応じて動作するレジスタへ，このサイクルに命令の結果を書き込むかと，書き込む値を求める関数．
    // 書き込みは，レジスタの値の変化ではなく，命令の結果をレジスタへ書き込む経路から調べる．同じ値の書き込みや，書き込んだ値が残らないレジスタへの書き込みも検出するためである．
    // 経路は次の4つで，どの経路の結果もどの番地を書き込み先にもできるため，すべてを調べる
    // (経路はこのALUの中にしか無いため，書き込みに応じた動作もALUに置く)．
    // 関数を呼ぶときは，assignではなくalways_combで求める．引数以外に読む値の変化でも求め直させるためである

    // 指定した番地のレジスタへ，このサイクルに命令の結果を書き込むか
    function automatic util_p::bool_t writes_result(
        machine_p::addr_t addr  // 調べるレジスタの番地
    );
        writes_result =
            // 前のサイクルに2本目のパイプラインで完了した命令の結果を書き込む
            (ex2_write_pending && ex2_pending_addr == addr)
            // または，複数サイクルかけて得た結果を書き込む
            || (late_write_valid && late_write_addr == addr)
            // または，割り算の余りを書き込む
            || (remainder_write_valid && remainder_write_addr == addr)
            // または，1本目のパイプラインの1サイクルで完了する命令の結果を書き込む
            || (ex_alu_write && rd_addr_r == addr);
    endfunction

    // 指定した番地のレジスタへ，このサイクルに書き込む命令の結果．書き込まない場合は0
    function automatic register_t written_result(
        machine_p::addr_t addr  // 調べるレジスタの番地
    );
        // 1サイクルに複数の経路が同じ番地へ書き込む場合は，レジスタへの書き込みで最後に残る値を選ぶ．
        // このため，レジスタへ後に代入する経路から順に調べる
        written_result =
            // 1本目のパイプラインの1サイクルで完了する命令の結果を書き込むなら，その結果
            (ex_alu_write && rd_addr_r == addr) ? write_value
            // 割り算の余りを書き込むなら，その余り
            : (remainder_write_valid && remainder_write_addr == addr) ? remainder_write_value
            // 複数サイクルかけて得た結果を書き込むなら，その結果
            : (late_write_valid && late_write_addr == addr) ? late_write_value
            // 前のサイクルに2本目のパイプラインで完了した命令の結果を書き込むなら，その結果
            : (ex2_write_pending && ex2_pending_addr == addr) ? ex2_alu_result_r
            // どの経路も書き込まなければ0
            : '0;
    endfunction

    // このサイクルに命令の結果をUARTのレジスタへ書き込むかと，書き込む値を求める
    // UARTのレジスタへの書き込みは，橋渡し回路(CPUとPSのUART0の間でバイトを受け渡すPL上の回路)への送信の指示や読み終えた通知を伝える
    // 書き込んだ値はUARTのレジスタに残らない(使わないビットとして0になる)ため，指示や通知は，UARTのレジスタの値からではなく書き込む値から読み取る
    logic      uart_write;
    register_t uart_write_value;
    always_comb begin
        uart_write       = writes_result(UART_ADDR);
        uart_write_value = written_result(UART_ADDR);
    end

    // UARTのレジスタへ指示や通知を書き込んだ次のサイクルか
    // 指示や通知は書き込んだ次のサイクルに橋渡し回路へ届き，その次のサイクルに橋渡し回路の状態へ反映される
    logic uart_settling = 1'b0;

    util_p::bool_t tcount_write;  // このサイクルに，TCOUNTへ命令の結果を書き込むか
    always_comb begin
        tcount_write = writes_result(TCOUNT_ADDR);
    end

    // ===== 確認段から実行段への受け渡し(組み合わせ回路) =====

    // 指定した番地のレジスタへの命令の結果の書き込みを終えておらず，確認段の命令がその番地を読み出すか
    function automatic util_p::bool_t hits_partial_write(
        machine_p::addr_t addr  // 調べるレジスタの番地
    );
        hits_partial_write =
            // 確認段の命令が，第1・第2オペランドのどちらかでその番地を読み出す
            (command_next1.rs1 == addr || command_next1.rs2 == addr)
            // かつ，次のいずれかの結果をこのサイクルか次のサイクルにその番地へ書き込む
            && (
                // 1本目のパイプラインでこのサイクルに完了する1サイクル命令の結果を，このサイクルに書き込む
                (ex_alu_write          && rd_addr_r            == addr)
                // 1本目のパイプラインでこのサイクルに完了する複数サイクル命令の結果を，このサイクルに書き込む
             || (late_write_valid      && late_write_addr      == addr)
                // 1本目のパイプラインでこのサイクルに完了する割り算の余りを，このサイクルに書き込む
             || (remainder_write_valid && remainder_write_addr == addr)
                // 2本目のパイプラインでこのサイクルに完了する命令の結果を，次のサイクルに書き込む
             || (ex2_completes         && ex2_rd_addr_r        == addr)
                // 2本目のパイプラインで前のサイクルに完了した命令の結果を，このサイクルに書き込む
             || (ex2_write_pending     && ex2_pending_addr     == addr)
            );
    endfunction

    // 一部だけ反映されるレジスタへの命令の結果の書き込みを終えておらず，確認段の命令がそのレジスタを読み出すか．
    // 一部だけ反映されるレジスタへ書き込む命令はレジスタ全体(32ビット)の値を書き込むが，書き込んだ値が残るのは
    // ピンへ出力するビットだけであり，ピンの値や周辺回路の状態を写すビットと使わないビットは書き込んだ値にならない．
    // 書き込む32ビットの値を，レジスタへの書き込みを待たずに確認段の命令へ渡す(フォワーディングする)ことはしない．
    // 渡すと，これらのビットが書き込んだ値になって誤るため．
    // 正しい値は書き込みを終えたレジスタからしか読めないため，確認段の命令を実行段へ進めず，レジスタを読めるようになるまで待たせる．
    // 書き込み先の番地から一部だけ反映されるかを求めず，該当する番地ごとに定数と比べるのは，
    // 比較を浅くし，dispatchを経て多数のレジスタの取り込み可否へ至る経路を伸ばさないため
    util_p::bool_t partial_hazard;
    always_comb begin
        // 該当するレジスタがなければ待たせない
        partial_hazard = 1'b0;
        // 全番地のうち，一部だけ反映されるレジスタへの書き込みを確認段の命令が読み出すものがあれば待たせる
        for (int i = 0; i <= REGISTER_MAX_ADDR; i++) begin
            // 一部だけ反映されるレジスタの番地だけを調べる(番地は定数のため，組み立て時に絞り込まれる)
            if (is_partially_reflected(i)) begin
                // その番地への書き込みを確認段の命令が読み出すなら待たせる
                partial_hazard |= hits_partial_write(i);
            end
        end
    end

    // 確認段の命令をこのサイクルに実行段へ渡すか
    logic dispatch;
    assign dispatch =
        // 確認段に命令が入っている
        check_occupied
        // かつ，読み飛ばす命令でない
        && !queue_skip[0]
        // かつ，実行段が空いているか，このサイクルに空く．実行段の命令が分岐・ジャンプで後の命令を捨てる場合も渡して
        // から捨てる(捨てるかを条件に含めると，分岐の比較結果から多数のレジスタの取り込み可否までの経路ができるため)
        && (!ex_occupied || ex_completes)
        // かつ，一部だけ反映されるレジスタへの書き込みが終わるのを待つ必要がない
        && !partial_hazard;

    // 確認段の命令が実行段へ渡すオペランドを，番地で指定したレジスタから読み出す．
    // 読み出す番地へ前の命令がこのサイクルに結果を書き込み，その結果を確認段で受け取る場合(ファイル冒頭の命令パイプライン処理の概要の「フォワーディング」を参照)は，
    // レジスタの値の代わりにその結果を返す
    function automatic register_t read_operand(
        machine_p::addr_t addr,  // 読み出すレジスタの番地
        register_t        pc     // 読み出す命令自身の番地
    );
        read_operand =
            // 読み出すのがプログラムカウンタなら，渡す命令自身の番地(仕様上，その命令自身の番地が読めるため)
            (addr == PC_ADDR) ? pc
            // 割り算がこのサイクルに余りを書き込む番地なら，その余り．商と同じ番地なら余りを優先する
            // (レジスタには後から代入する余りが残り，商を優先すると読む値とレジスタの中身が食い違うため)
            : (remainder_write_valid && remainder_write_addr == addr) ? remainder_write_value
            // 複数サイクル命令がこのサイクルに結果を書き込む番地なら，その結果
            : (late_write_valid      && late_write_addr      == addr) ? late_write_value
            // それ以外は，前のサイクルに完了した2本目の結果を含めたレジスタの値．
            // 2本目の結果は，このサイクルに完了する複数サイクル命令より前の命令の結果であるため，複数サイクル命令の結果より優先度を下げる
            : register_value(addr);
    endfunction

    // ===== 例外の検出(組み合わせ回路) =====
    // 例外を次の2つに分け，それぞれを検出したかを求める．検出した例外は，メインの順序回路の「例外と割り込みの処理」で扱う
    // - カーネルモードのメモリの例外: カーネルモードで，実行段の命令がメモリを読み書きする番地が，読み書きしてよい範囲を外れる例外．
    //   検出したら停止する
    // - それ以外の例外: 取得段・確認段・実行段のいずれかで検出する例外．例外を起こした命令のプログラムカウンタ・例外の原因もあわせて求める．
    //   カーネルモードなら停止し，ユーザーモードなら例外ハンドラへ飛ぶ
    // カーネルモードのメモリの例外を分けるのは，その検出が番地を求める加算器を通るためである．
    // その検出を例外ハンドラへ飛ぶかの判定に含めると，加算器から，例外ハンドラへ飛ぶときに書き込むレジスタまでの経路が長くなり，
    // クロックの周期に収まらない．
    // カーネルモードのメモリの例外は停止するだけで，戻り先と原因を書き込まないため，分けて求められる
    // それ以外の例外を1サイクルに検出する段は多くとも1つである．理由は段ごとに次のとおり
    // - 取得段: パイプラインが空のときだけ検出する
    // - 確認段: 実行段が空いているか，このサイクルに完了するときだけ検出する
    // - 実行段: 例外を検出した命令は完了しない

    // 実行段の命令が，このサイクルにメモリへの読み書きの要求を出す段階にあるか．番地が範囲内なら要求を出し，範囲外なら例外になる．
    // メモリを読み書きする命令が要求を出す前の状態のうち，番地の変換結果を控えるサイクル(ユーザーモードで控える前)を除いたものである
    util_p::bool_t ex_mem_requesting;
    assign ex_mem_requesting =
        // 実行段に命令がある
        ex_occupied
        // かつ，カーネルモードか，ユーザーモードで番地の変換結果を控え終えている
        && (kernel_mode || user_mem_translated)
        // かつ，要求を出す前のCALL・RET・M系の命令である
        && (
            // 戻り先の書き込みを要求する前のCALL
            (command.m_type == J_TYPE && func_r == CALL && ram_write_state == IDLE)
            // 戻り先の読み出しを要求する前のRET
         || (command.m_type == J_TYPE && func_r == RET && ram_read_state == IDLE)
            // 読み込みを要求する前のRM・RMR
         || (command.m_type == M_TYPE && (func_r == RM || func_r == RMR) && ram_read_state == IDLE)
            // 書き込みを要求する前のWM・WMR
         || (command.m_type == M_TYPE && (func_r == WM || func_r == WMR) && ram_write_state == IDLE)
        );

    // 実行段の割り算が，このサイクルに除数が0と分かったか(除数が0なら除算IPへ送信しない)
    util_p::bool_t ex_divide_by_zero;
    assign ex_divide_by_zero =
        // 実行段に命令がある
        ex_occupied
        // かつ，除算IPへ送信する前の割り算である
        && command.m_type == P_TYPE && (func_r == DIV || func_r == DIVU) && div_state == IDLE
        // かつ，除数が0である
        && rs2_val == '0;

    // カーネルモードのメモリの例外を検出したか
    util_p::bool_t kernel_mem_exception_detected;
    assign kernel_mem_exception_detected =
        // カーネルモードである
        kernel_mode
        // かつ，実行段の命令がメモリへの読み書きの要求を出す段階にある
        && ex_mem_requesting
        // かつ，読み書きする番地が，読み書きしてよい範囲を外れる
        && !mem_address_in_range;

    // それ以外の例外の検出結果
    util_p::bool_t       other_exception_detected;  // それ以外の例外を検出したか
    register_t           exception_pc;              // 例外を起こした命令のプログラムカウンタ(例外を検出したときだけ意味を持つ)
    exception_cause_enum exception_cause;           // 例外の原因(例外を検出したときだけ意味を持つ)
    always_comb begin
        // 既定値として「検出しない」を与え，例外を検出した段があれば上書きする
        other_exception_detected = 1'b0;
        exception_pc             = ex_pc;
        exception_cause          = EXCEPTION_NONE;
        // 取得段: 命令を置けない番地(カーネルモードではROMへ渡せる幅に収まらない番地，ユーザーモードでは範囲外の番地)の命令を取得しようとした
        if (
            // パイプラインが空になり，次の命令の取得を始める時点である
            pipeline_drained
            // かつ，命令を置けない番地を指している
            && !fetch_pc_in_region
            // かつ，割り込みハンドラへ飛ばない(飛ぶ場合はその番地の命令を取得せず，割り込みハンドラから戻った後に検出する)
            && !interrupt_jump
        ) begin
            other_exception_detected = 1'b1;
            exception_pc             = fetch_pc;
            exception_cause          = EXCEPTION_FETCH;
        end
        // 確認段: 実行できない命令を実行段へ渡そうとした(実行段の命令が後の命令を捨てる場合は，実行されないため除く)
        else if (dispatch && !check_executable1 && !ex_redirects) begin
            other_exception_detected = 1'b1;
            exception_pc             = queue_pc[0];
            // 原因を，カーネルモードなら実行できるかで分ける
            exception_cause          =
                // カーネルモードなら実行できる命令なら，カーネルモードでだけ実行できる命令である
                check_executable1_in_kernel ? EXCEPTION_PRIVILEGED
                // それ以外は，不正な命令(カーネルモードでも実行できない命令)である
                : EXCEPTION_ILLEGAL;
        end
        // 実行段: 割り算の除数が0である
        else if (ex_divide_by_zero) begin
            other_exception_detected = 1'b1;
            exception_cause          = EXCEPTION_DIVIDE_ZERO;
        end
        // 実行段: ユーザーモードで，メモリを読み書きする番地が，読み書きしてよい範囲を外れる．
        // 範囲内かは，番地の変換結果を控えるときに判定した結果を使う
        else if (
            // ユーザーモードである
            !kernel_mode
            // かつ，実行段の命令がメモリへの読み書きの要求を出す段階にある
            && ex_mem_requesting
            // かつ，控えた判定の結果が範囲外である
            && !user_mem_in_range_r
        ) begin
            other_exception_detected = 1'b1;
            exception_cause          = EXCEPTION_MEMORY;
        end
    end

    // ユーザーモードで変換結果を控えるタスク．mem_addressが範囲内かと，対応するメインメモリ上の番地を控える
    task automatic translate_user_mem_address();
        // 控えたことを記録する(次のサイクルに，控えた値で要求を出すため)
        user_mem_translated         <= 1'b1;
        // 領域の中の番地が範囲内かを控える
        user_mem_in_range_r         <= user_address_in_range(mem_address);
        // メインメモリ上の番地を控える
        user_mem_ram_address_r      <= user_ram_address(mem_address);
    endtask

    // メモリを読み書きする命令が，メモリへ要求を出す際に呼ぶタスク．要求を出すまで，命令の実行を始めたサイクルから毎サイクル呼ぶ．
    // ユーザーモードで番地の変換結果をまだ控えていなければ，控えるだけにし，要求は次のサイクルに出す．
    // メモリへ出す番地には，命令から見た番地に対応するメインメモリ上の番地を使う．
    // 命令から見た番地が読み書きしてよい範囲を外れる場合は，メモリへ要求を出さない(例外として「例外の検出」の組み合わせ回路が検出する)．
    // このため，例外を起こした命令は，折り返した番地を含めてメモリ・レジスタをいずれも書き換えない
    task automatic request_ram_read(
        input machine_p::mask_t mask  // 読み込むバイトの指定
    );
        // ユーザーモードで，番地の変換結果をまだ控えていなければ，控えるだけにする
        if (
            // ユーザーモードである
            !kernel_mode
            // かつ，番地の変換結果をまだ控えていない
            && !user_mem_translated
        ) begin
            // 範囲内かとメインメモリ上の番地を控える(要求は次のサイクルに出す)
            translate_user_mem_address();
        end
        // 読み書きしてよい範囲に収まっていれば，要求を出す
        else if (mem_address_in_range) begin
            // 控えた変換結果を使い終えたことを記録する(次のメモリを読み書きする命令で控え直すため)
            user_mem_translated <= 1'b0;
            // 実行を指示
            ram_read_state   <= EXECUTE;
            // 実行状態であることを送る
            ram_read.valid   <= 1'b1;
            // マスク情報を送る
            ram_read.mask    <= mask;
            // アドレス情報を送る
            ram_read.address <= mem_ram_address;
        end
    endtask
    task automatic request_ram_write(
        input machine_p::mask_t mask,  // 書き込むバイトの指定
        input register_t        data   // 書き込むデータ
    );
        // ユーザーモードで，番地の変換結果をまだ控えていなければ，控えるだけにする
        if (
            // ユーザーモードである
            !kernel_mode
            // かつ，番地の変換結果をまだ控えていない
            && !user_mem_translated
        ) begin
            // 範囲内かとメインメモリ上の番地を控える(要求は次のサイクルに出す)
            translate_user_mem_address();
        end
        // 読み書きしてよい範囲に収まっていれば，要求を出す
        else if (mem_address_in_range) begin
            // 控えた変換結果を使い終えたことを記録する(次のメモリを読み書きする命令で控え直すため)
            user_mem_translated <= 1'b0;
            // 実行を指示
            ram_write_state   <= EXECUTE;
            // 実行状態であることを送る
            ram_write.valid   <= 1'b1;
            // マスク情報を送る
            ram_write.mask    <= mask;
            // アドレス情報を送る
            ram_write.address <= mem_ram_address;
            // 命令から見た番地を控える(CALLが下げたスタックポインタの値に使う)
            ram_write_requested_address <= ram_p::address_bus_t'(mem_address);
            // データを送る
            ram_write.data    <= data;
        end
    endtask

    // 動作状態をカーネルモードへ切り替え，カーネルモードからの戻り先を書き込むタスク
    task automatic enter_kernel_mode(
        input register_t return_pc  // カーネルモードからの戻り先に書き込むプログラムカウンタ
    );
        // 戻り先を書き込む
        register[KRET_ADDR] <= return_pc;
        // カーネルモードへ切り替える
        kernel_mode <= 1'b1;
    endtask

    // 以下の3つのタスクは，ユーザーモードで例外ハンドラ・割り込みハンドラ(以下，まとめてハンドラと書く)へ飛ぶときに使う．
    // ハンドラの番地・カーネルモードからの戻り先・例外の原因のレジスタは，前の命令の結果を経由せずに直接読み書きする．理由は次のとおり
    // - ハンドラの番地: ユーザーモードでは書き換える命令を実行できず，カーネルモードで書き込んだ値は，
    //   ユーザーモードへ移るSYSRETが完了するまでにレジスタへ書き込まれている
    // - 戻り先と原因: ハンドラの命令が確認段に届くのは，書き込んだ後になる

    // ハンドラの番地から取得し直し，パイプラインを空にするタスク
    task automatic redirect_to_handler(
        input register_t handler_pc  // ハンドラの番地
    );
        // 次のサイクルに，ハンドラの番地から取得し直す
        redirect_pending <= 1'b1;
        redirect_pc      <= handler_pc;
        // 実行段と命令キューを空にする．ユーザーモードの命令は1命令ずつ実行するため，これでパイプラインが空になる
        // (例外では例外を起こした命令だけが残っており，割り込みハンドラへ飛ぶのはパイプラインが空のときである)
        ex_occupied  <= 1'b0;
        ex2_occupied <= 1'b0;
        queue_count  <= '0;
        // 番地の変換結果を控えたまま例外を起こした場合に，次のメモリを読み書きする命令で控え直させる
        user_mem_translated <= 1'b0;
    endtask

    // ユーザーモードで例外を検出したときに，例外ハンドラへ飛ぶタスク．
    // 例外を起こした命令のプログラムカウンタと原因を書き込み，カーネルモードへ切り替えて，例外ハンドラの番地から取得し直す
    task automatic jump_to_exception_handler();
        // 例外を起こした命令のプログラムカウンタを戻り先に書き込み，カーネルモードへ切り替える
        enter_kernel_mode(exception_pc);
        // 原因を書き込む
        register[ECAUSE_ADDR] <= register_t'(exception_cause);
        // 例外ハンドラの番地から取得し直し，パイプラインを空にする
        redirect_to_handler(register[EENTRY_ADDR]);
    endtask

    // ユーザーモードで割り込み周期が0以外のときに，割り込みが保留中のままパイプラインが空になったら，割り込みハンドラへ飛ぶタスク
    task automatic jump_to_interrupt_handler();
        // 取得しようとした命令のプログラムカウンタを戻り先に書き込み，カーネルモードへ切り替える(SYSRETで戻ると，その命令から再開する)．
        // 例外の原因のレジスタは書き換えない(割り込みは，例外と別のハンドラへ飛ぶことで見分けるため)
        enter_kernel_mode(fetch_pc);
        // 保留中の割り込みを取り消す
        interrupt_pending <= 1'b0;
        // 割り込みハンドラの番地から取得し直し，パイプラインを空にする
        redirect_to_handler(register[IENTRY_ADDR]);
    endtask

    // 組み合わせ回路
    always_comb begin
        // 機械語を分解してもらう
        command.machine = current_instruction;

        // メモリのバースト転送はオミットする
        ram_read.last = 1'b1;
        ram_write.last = 1'b1;

        // LED・RGB LED
        led     = register[LED_ADDR][3:0];
        rgb_led = register[RGB_LED_ADDR][5:0];

        // Pmod A・Pmod B
        ja = register[PMOD_A_ADDR][7:0];
        jb = register[PMOD_B_ADDR][7:0];

        // Arduino
        ar = register[AR0_7_ADDR][7:0];
        a       = register[AR_MISC_ADDR][2];
        ar_sda  = register[AR_MISC_ADDR][1];
        ar_scl  = register[AR_MISC_ADDR][0];

        // Arduino SPI．MISOは下のIO取り込みでレジスタへミラーする
        ck_mosi = register[SPI_ADDR][1];
        ck_sck  = register[SPI_ADDR][2];
        ck_ss   = register[SPI_ADDR][0];

        // Ethernetモジュール．INTn・MISOは「IOからレジスタへの取り込み・使わないビットの0固定」でレジスタへ取り込む
        eth_rstn = register[AR8_13_ADDR][1];
        eth_csn  = register[AR8_13_ADDR][2];
        eth_mosi = register[AR8_13_ADDR][3];
        eth_sck  = register[AR8_13_ADDR][5];

        // ラズパイヘッダー．GPIOn(n=8〜26)はgpio[n]に対応する．GPIO0〜7はヘッダーへ出力しない
        gpio = {register[GPIO3_ADDR][2:0], register[GPIO2_ADDR][7:0], register[GPIO1_ADDR][7:0]};

        // ROMへ取得用のプログラムカウンタを含む組の番地を出す．番地を出さないサイクル(fetch_requestが偽)の結果は取り込まない．
        // ROMへ渡せる幅に収まらない上位ビットは捨てられるが，その場合はfetch_requestが偽になる．
        // 最下位ビットを0・1にした番地をそれぞれ偶数番地・奇数番地とし，加算器を経ずに組の2つの番地を作る
        rom_read1.pc = rom_p::pc_bus_t'({fetch_pc[31:1], 1'b0});
        rom_read2.pc = rom_p::pc_bus_t'({fetch_pc[31:1], 1'b1});
    end

    // 外部ピンからの非同期入力の同期化．準安定状態をシフトレジスタで消してからメインの順序回路で取り込む
    // メインの順序回路とブロックを分けているのは，リセット中・停止中も止めずに動かし続けるため
    // 準安定状態を消すだけでチャタリングは除去しない
    always_ff @(posedge clk) begin
        // タクトスイッチ
        btn_sync <= {btn_sync[0], btn};
        // DIPスイッチ
        sw_sync <= {sw_sync[0], sw};
        // Arduino SPIのMISO
        miso_sync <= {miso_sync[0], ck_miso};
        // EthernetモジュールのINTn・MISO
        eth_intn_sync <= {eth_intn_sync[0], eth_intn};
        eth_miso_sync <= {eth_miso_sync[0], eth_miso};
    end

    // メインの順序回路
    always_ff @(posedge clk) begin
        // リセット
        if (!resetn || is_halted) begin
            // 取得段・命令キュー・実行段をリセット
            fetch_next_pc <= '0;
            redirect_pending <= 1'b0;
            redirect_pc <= '0;
            early_jump_pending <= 1'b0;
            early_jump_pc <= '0;
            rom_arrived <= 1'b0;
            rom_arrived_pc <= '0;
            queue_instruction <= '{default: nop()};
            queue_pc <= '{default: '0};
            queue_pc_valid <= '{default: 1'b1};
            queue_early_jump <= '{default: 1'b0};
            queue_skip <= '{default: 1'b0};
            queue_count <= '0;
            fetching_from_ram <= 1'b0;
            fetching_upper_word <= 1'b0;
            ram_fetch_lower_r <= '0;
            ex_occupied <= 1'b0;
            ex_pc <= '0;
            branch_target_r <= '0;
            current_instruction <= nop();
            ex_early_jump <= 1'b0;
            rs1_val_r <= '0;
            rs2_val_r <= '0;
            rd_addr_r <= '0;
            func_r <= '0;
            imm_r <= '0;
            mask_r <= '0;
            ex1_alu_result_r <= '0;
            rs1_from_ex1_alu_r <= 1'b0;
            rs2_from_ex1_alu_r <= 1'b0;
            rs1_from_ex2_alu_r <= 1'b0;
            rs2_from_ex2_alu_r <= 1'b0;
            ex2_occupied <= 1'b0;
            ex2_m_type_r <= '0;
            ex2_func_r <= '0;
            ex2_rd_addr_r <= '0;
            ex2_imm_r <= '0;
            ex2_rs1_val_r <= '0;
            ex2_rs2_val_r <= '0;
            ex2_alu_result_r <= '0;
            ex2_write_pending <= 1'b0;
            ex2_pending_addr <= '0;
            ex2_rs1_from_ex1_alu_r <= 1'b0;
            ex2_rs2_from_ex1_alu_r <= 1'b0;
            ex2_rs1_from_ex2_alu_r <= 1'b0;
            ex2_rs2_from_ex2_alu_r <= 1'b0;

            // 掛け算回路用
            mul_state <= IDLE;
            mul_result_r <= '0;

            // 割り算回路用
            div_divisor_tdata <= '0;
            div_divisor_tvalid <= 1'b0;
            div_dividend_tdata <= '0;
            div_dividend_tvalid <= 1'b0;
            divu_divisor_tdata <= '0;
            divu_divisor_tvalid <= 1'b0;
            divu_dividend_tdata <= '0;
            divu_dividend_tvalid <= 1'b0;
            div_state <= IDLE;

            // メモリの読み込み・書き出し状態をリセット
            ram_read_state <= IDLE;
            ram_write_state <= IDLE;

            // UARTの橋渡し回路への指示を取り消す
            uart_tx_push <= 1'b0;
            uart_tx_data <= '0;
            uart_rx_pop <= 1'b0;
            uart_settling <= 1'b0;

            // 保留中の割り込みを取り消す
            interrupt_pending <= 1'b0;

            // メモリ読み書き
            ram_read.address <= 0;
            ram_read.mask <= 0;
            ram_read.valid <= 0;
            ram_write.address <= 0;
            ram_write_requested_address <= '0;
            user_mem_translated <= 1'b0;
            user_mem_in_range_r <= 1'b0;
            user_mem_ram_address_r <= '0;
            ram_write.data <= 0;
            ram_write.mask <= 0;
            ram_write.valid <= 0;

            // レジスタ
            register <= REGISTER_INIT;

            // 動作状態をカーネルモードに戻す
            kernel_mode <= 1'b1;

            // カーネルモードで例外を検出して停止した状態は，外部からのリセットが
            // 入っているときだけ解除する．自ら解除するとプログラムの先頭から
            // 同じ命令を踏み直すだけになるため，解除の判断は外部に委ねる．
            // このリセット信号はPS側が出すものをリセット整形用のIP(proc_sys_reset)を
            // 通して受け取っており，ボタンから直接入ってくることはないため，
            // チャタリングによって解除が何度も繰り返されることはない
            if (!resetn) begin
                is_halted <= 1'b0;
            end
        end
        // 命令実行
        else begin
            // ===== 取得段: ROMからの命令の取得 =====

            // ROMへ番地を出したら，次のサイクルに届く命令を命令キューへ取り込めるよう番地を控える．
            // 分岐・ジャンプで取得し直す場合と，先行取得する場合は，出した番地の結果を捨てるため控えない
            rom_arrived <= fetch_request && !ex_redirects && !push_early_jump;
            if (fetch_request) begin
                rom_arrived_pc <= fetch_pc;
            end
            // 順番どおりに取得する番地を，このサイクルに取得した番地(取得し直すサイクルなら飛び先)の次へ進める．
            // 飛び先へ進む場合は，次のサイクルにfetch_pcが控えた飛び先へ置き換える．
            // 飛び先を控えるのは，次の時点である
            // - 実行段の分岐・ジャンプで，取得し直すと決まった時点
            // - 例外ハンドラ・割り込みハンドラへ飛ぶ処理で，取得し直すと決まった時点
            // - 先行取得すると決まった時点
            fetch_next_pc <=
                // ROMへ番地を出したなら，組の2命令を取得したため次の組の偶数番地
                fetch_request ? {fetch_pc[31:1] + 31'd1, 1'b0}
                // メインメモリから命令を取り込み終えたなら，次の番地
                : ram_arrived ? fetch_pc + 1
                // どちらでもなければ，fetch_pcを最下位ビットごと保持する
                // (控えた飛び先から取得し始められなかった場合に，その飛び先を引き継ぐため)
                : fetch_pc;
            // 実行段が分岐・ジャンプで後の命令を捨てるかと，その飛び先を控える
            redirect_pending <= ex_redirects;
            redirect_pc <= next_pc;
            // ROMから届いた命令を先行取得するかと，その飛び先を控える
            early_jump_pending <= push_early_jump;
            early_jump_pc <= early_jump_target;

            // ===== 取得段: メインメモリからの命令の取得 =====

            // 取得用のプログラムカウンタが指す命令をROMから取得せず，パイプラインが空になったら，メインメモリから取得する．
            // 次の場合は取得しない
            // - 割り込みハンドラへ飛ぶ場合: 取得しようとした命令は，割り込みハンドラから戻った後に取得する
            // - 命令を置けない番地を指している場合: 例外として「例外の検出」の組み合わせ回路が検出する
            // パイプラインが空になるのを待つのは，実行中の命令とメインメモリの読み出しポートを取り合わないためと，
            // 前の命令が分岐・ジャンプで飛び先を変える可能性や，メインメモリへ命令を書き込み終えていない可能性があるため
            if (pipeline_drained) begin
                // 領域の中の番地を指していて，割り込みハンドラへ飛ばなければ，命令の下位ワードの読み出しを要求する
                if (
                    // 領域の中の番地を指している
                    fetch_pc_in_region
                    // かつ，割り込みハンドラへ飛ばない
                    && !interrupt_jump
                ) begin
                    ram_read.valid   <= 1'b1;
                    ram_read.mask    <= 4'hf;
                    ram_read.address <= fetch_lower_address;
                    fetching_from_ram <= 1'b1;
                    fetching_upper_word <= 1'b0;
                end
            end

            // メインメモリからの命令の取り込み．下位ワード・上位ワードの順に読み出す．
            // 例外と割り込みを処理するのは，命令の読み出しの要求を出す前か，読み出しを終えた後に限られる．
            // 取得段の例外と割り込みは読み出しの要求を出す前に処理し，読み出し中はパイプラインが空のため確認段・実行段の例外も起きないためである．
            // これを前提に，停止時と，例外ハンドラ・割り込みハンドラへ飛ぶときに，メインメモリの読み出しを取り消す処理は置いていない(メインメモリはresetnでのみリセットされる)
            if (fetching_from_ram && ram_read.ready) begin
                // 下位ワード(イミディエイトデータ)を控え，続けて上位ワードを読む．validを下ろさずに番地だけを
                // 変えると，メインメモリは完了を返した次のサイクルに待機へ戻った時点で新しい要求として受け付ける
                // (一度下ろすと，上げ直すまでの1サイクルが余分にかかる)
                if (!fetching_upper_word) begin
                    ram_fetch_lower_r <= ram_read.data;
                    ram_read.address <= fetch_upper_address;
                    fetching_upper_word <= 1'b1;
                end
                // 上位ワード(命令語)が届いて命令が揃ったので，読み出しを終える(命令は命令キューへ取り込む)
                else begin
                    ram_read.valid <= 1'b0;
                    fetching_from_ram <= 1'b0;
                    fetching_upper_word <= 1'b0;
                end
            end

            // ===== 取り込み段 =====

            // 命令キューの各位置を，確認段の命令を実行段へ渡すかに応じて，求めておいた次の値へ更新する
            for (int i = 0; i < QUEUE_DEPTH; i++) begin
                queue_instruction[i] <= queue_instruction_next[dispatch][i];
                queue_pc[i]          <= queue_pc_next[dispatch][i];
                queue_pc_valid[i]    <= queue_pc_valid_next[dispatch][i];
                queue_early_jump[i]  <= queue_early_jump_next[dispatch][i];
                queue_skip[i]        <= queue_skip_next[dispatch][i];
            end
            // 命令キューの命令数を，分岐・ジャンプで取得し直す場合は0にし，それ以外は実行段へ渡すかに応じて求めておいた値にする
            if (ex_redirects) begin
                queue_count <= '0;
            end
            else begin
                queue_count <= queue_count_next[dispatch];
            end

            // ===== 確認段: 実行段への受け渡し =====

            // 実行できない命令は実行段へ渡さない．その命令は，実行段の命令が後の命令を捨てる場合は捨てられ，
            // それ以外は例外として「例外の検出」の組み合わせ回路が検出する
            if (dispatch) begin
                // 実行できる命令は，実行に使う値と命令の内容を実行段へ渡す
                if (check_executable1) begin
                    // 第1・第2オペランドの読み出し値を選ぶ
                    rs1_val_r <= read_operand(command_next1.rs1, queue_pc[0]);
                    rs2_val_r <= read_operand(command_next1.rs2, queue_pc[0]);
                    // 確認段の命令が，実行段の命令の演算結果を使うかを，第1・第2オペランドごとに印として渡す．
                    // 実行段の1本目・2本目のパイプラインの命令がこのサイクルに1サイクルで結果を求めてレジスタへ書き込む命令であり，
                    // その書き込み先が読み出しアドレスと同じなら使う(プログラムカウンタは書き込み先にならないため重ならない)．
                    // 結果そのものは，実行段がこのサイクルに演算してパイプラインごとに保持し，次のサイクルに
                    // 実行段で演算する前にフォワーディングする．複数サイクル命令の結果のように確認段でフォワーディングしないのは，
                    // 演算回路からここまでの経路が1クロックに収まらないため
                    rs1_from_ex1_alu_r <= ex_alu_write  && (rd_addr_r     == command_next1.rs1);
                    rs2_from_ex1_alu_r <= ex_alu_write  && (rd_addr_r     == command_next1.rs2);
                    rs1_from_ex2_alu_r <= ex2_completes && (ex2_rd_addr_r == command_next1.rs1);
                    rs2_from_ex2_alu_r <= ex2_completes && (ex2_rd_addr_r == command_next1.rs2);
                    rd_addr_r <= command_next1.rd;
                    func_r    <= command_next1.func;
                    imm_r     <= command_next1.imm;
                    mask_r    <= command_next1.mask;
                    current_instruction <= queue_instruction[0];
                    ex_early_jump       <= queue_early_jump[0];

                    // 同時実行する2番目の命令は，2本目のパイプラインへ先頭と同じ方法で読み出した値と命令の内容を渡す．
                    // 先頭が書き込むレジスタを2番目が読まないことは同時実行の条件で確かめているため，先頭の結果を受け取る印は要らない
                    if (check_pair) begin
                        ex2_rs1_val_r         <= read_operand(command_next2.rs1, queue_pc[1]);
                        ex2_rs2_val_r         <= read_operand(command_next2.rs2, queue_pc[1]);
                        ex2_rs1_from_ex1_alu_r <= ex_alu_write  && (rd_addr_r     == command_next2.rs1);
                        ex2_rs2_from_ex1_alu_r <= ex_alu_write  && (rd_addr_r     == command_next2.rs2);
                        ex2_rs1_from_ex2_alu_r <= ex2_completes && (ex2_rd_addr_r == command_next2.rs1);
                        ex2_rs2_from_ex2_alu_r <= ex2_completes && (ex2_rd_addr_r == command_next2.rs2);
                        ex2_m_type_r  <= command_next2.m_type;
                        ex2_func_r    <= command_next2.func;
                        ex2_rd_addr_r <= command_next2.rd;
                        ex2_imm_r     <= command_next2.imm;
                    end
                end
            end

            // ===== 前のサイクルに2本目のパイプラインで完了した命令の結果の書き込み =====
            // 後の命令がどの段にいるかによらず，完了した次のサイクルに書き込む．このサイクルに書き込む結果のうち最も前の命令の
            // 結果であるため，同じ番地へ書き込む後の命令の結果が残るよう，命令によるレジスタへの他の代入より前に置く
            if (ex2_write_pending) begin
                register[ex2_pending_addr] <= ex2_alu_result_r;
            end

            // ===== 実行段: 複数サイクルかかる命令の要求と応答待ち =====
            // 完了の判定と結果の書き込みは，ここではなく実行段の完了判定(ex_completes)と下の共通の処理で行う
            if (ex_occupied) begin
                // 関数タイプごとに実行
                unique case (command.m_type)
                    // 処理を実行しない(N系)．不正な値が入っても全て無視する
                    N_TYPE: begin
                    end

                    // 演算系(P系)
                    P_TYPE: begin
                        unique case (func_r)
                            // 1サイクルで完了する演算は，共通の処理で結果を書き込むだけで，ここで行うことはない
                            AND, OR, XOR, NOT, NAND, ADD, SUB: begin
                            end

                            // 掛け算．結果が確定するまで1サイクル待ってから完了する
                            MUL: begin
                                unique case (mul_state)
                                    // 乗算を実行し，結果が確定するまで待つ
                                    IDLE: begin
                                        mul_result_r <= rs1_val * rs2_val;
                                        mul_state <= RESPONSE;
                                    end

                                    // 確定した乗算結果を書き込んで完了する
                                    RESPONSE: begin
                                        mul_state <= IDLE;
                                    end

                                    // その他
                                    default: begin
                                        is_halted <= 1'b1;
                                    end
                                endcase
                            end

                            // 割り算．DIVは符号あり，DIVUは符号なしの除算IPで計算する
                            DIV, DIVU: begin
                                unique case (div_state)
                                    // 命令に対応する除算IPへ入力を送信
                                    IDLE: begin
                                        // 除数が0なら送信しない(例外として「例外の検出」の組み合わせ回路が検出する)
                                        if (rs2_val == '0) begin
                                            ;
                                        end
                                        // 符号あり除算
                                        else if (func_r == DIV) begin
                                            div_dividend_tdata   <= rs1_val;
                                            div_divisor_tdata    <= rs2_val;
                                            div_dividend_tvalid  <= 1'b1;
                                            div_divisor_tvalid   <= 1'b1;
                                            div_state <= EXECUTE;
                                        end
                                        // 符号なし除算
                                        else if (func_r == DIVU) begin
                                            divu_dividend_tdata  <= rs1_val;
                                            divu_divisor_tdata   <= rs2_val;
                                            divu_dividend_tvalid <= 1'b1;
                                            divu_divisor_tvalid  <= 1'b1;
                                            div_state <= EXECUTE;
                                        end
                                        // 割り算以外の命令はどちらの除算IPへも送信できないため停止する
                                        // (DIV・DIVUの場合分けの中のため来ない．来た場合は回路の不具合として，動作状態によらず停止する)
                                        else begin
                                            is_halted <= 1'b1;
                                        end
                                    end

                                    // IPはtreadyなし（常にready）なので1サイクル待ってRESPONSEへ．
                                    // 送信しなかった側のIPのtvalidは元から0のため，どちらへ送ったかによらず両方を下ろす
                                    EXECUTE: begin
                                        div_dividend_tvalid  <= 1'b0;
                                        div_divisor_tvalid   <= 1'b0;
                                        divu_dividend_tvalid <= 1'b0;
                                        divu_divisor_tvalid  <= 1'b0;
                                        div_state <= RESPONSE;
                                    end

                                    // 計算結果が返ってくるまで待機し，返ってきたら商・余りを書き込んで完了する
                                    RESPONSE: begin
                                        if (div_result_tvalid) begin
                                            div_state <= IDLE;
                                        end
                                    end
                                    default: begin
                                        is_halted <= 1'b1;
                                    end
                                endcase
                            end
                            default: begin
                                is_halted <= 1'b1;
                            end
                        endcase
                    end

                    // シフト系
                    S_TYPE: begin
                        unique case (func_r)
                            // 共通の処理でシフト結果を書き込むだけで，ここで行うことはない
                            SLL, SRL, SLA, SRA: begin
                            end
                            default: begin
                                is_halted <= 1'b1;
                            end
                        endcase
                    end

                    // 代入系
                    A_TYPE: begin
                        // 命令がMOVなら，共通の処理で代入値(イミディエイトデータまたはrs1)を書き込むだけで，ここで行うことはない
                        if (func_r != MOV) begin
                            is_halted <= 1'b1;
                        end
                    end

                    // 分岐系
                    F_TYPE: begin
                        unique case (func_r)
                            // 共通の処理で比較結果を反映した番地へ進むだけで，ここで行うことはない
                            EQ, NE, LT, GT, ELT, EGT, LTU, GTU, ELTU, EGTU: begin
                            end
                            // 定義されていない比較方法は実行できない
                            default: begin
                                is_halted <= 1'b1;
                            end
                        endcase
                    end

                    // ジャンプ系
                    J_TYPE: begin
                        // 命令ごとに処理実行
                        unique case (func_r)
                            // ジャンプ．共通の処理で飛び先へ進むだけで，ここで行うことはない
                            JMP: begin
                            end

                            // 関数呼び出し
                            CALL: begin
                                unique case (ram_write_state)
                                    // 戻り先(呼び出しの次の番地)を，スタックポインタの1ワード下へ書き込む
                                    IDLE: begin
                                        request_ram_write(4'hf, sequential_pc);
                                    end

                                    // 書き込みが完了したら書き込みを終える(スタックポインタの更新と飛び先へ進むのは共通の処理で行う)
                                    EXECUTE: begin
                                        if (ram_write.ready) begin
                                            ram_write_state <= IDLE;
                                            ram_write.valid <= 1'b0;
                                        end
                                    end

                                    // その他
                                    default: begin
                                        is_halted <= 1'b1;
                                    end
                                endcase
                            end

                            // 関数リターン
                            RET: begin
                                unique case (ram_read_state)
                                    // スタックポインタが指す番地から戻り先を読み出す
                                    IDLE: begin
                                        request_ram_read(4'hf);
                                    end

                                    // 読み出しが完了したら，下ろした戻り先の分スタックポインタを上げる(戻り先へは共通の処理で進む)
                                    EXECUTE: begin
                                        if (ram_read.ready) begin
                                            ram_read_state <= IDLE;
                                            ram_read.valid <= 1'b0;
                                            register[SP_ADDR] <= register[SP_ADDR] + 4;
                                        end
                                    end

                                    // その他
                                    default: begin
                                        is_halted <= 1'b1;
                                    end
                                endcase
                            end

                            // システムコール．戻り先(次の命令の番地)を保存し，カーネルモードへ切り替える(システムコールハンドラへ進むのは共通の処理で行う)．
                            // 戻り先は，確認段へ回さずにカーネルモードからの戻り先のレジスタへ直接書き込む．
                            // 後の命令は捨てられ，システムコールハンドラの番地にある命令が確認段に届くのは，書き込んだ後になるため．
                            // システムコールは他の命令と同時実行しない．常に1本目で実行し，そのとき2本目には命令が入らない．
                            // システムコールより前の別の2命令を同時実行していた場合は，その2本目の命令の結果も，システムコールが完了するこのサイクルにレジスタへ書き込まれる．
                            // 書き込み先がこのレジスタと同じ場合に戻り先を残すため，戻り先の代入は，2本目の命令の結果の代入より後に置いている
                            SYSCALL: begin
                                enter_kernel_mode(sequential_pc);
                            end

                            // カーネルモードからの復帰．ユーザーモードへ切り替える(戻り先へ進むのは共通の処理で行う)
                            SYSRET: begin
                                kernel_mode <= 1'b0;
                            end

                            // それ以外はオミット
                            default: begin
                                is_halted <= 1'b1;
                            end
                        endcase
                    end

                    // メモリ系
                    M_TYPE: begin
                        unique case (func_r)
                            // メモリ読み込み(RMは番地をそのまま，RMRはレジスタ相対で指定する)
                            RM, RMR: begin
                                unique case (ram_read_state)
                                    // 待機
                                    IDLE: begin
                                        request_ram_read(mask_r);
                                    end

                                    // メモリ読み込み実行
                                    EXECUTE: begin
                                        // 読み込みが完了したなら(読んだ値は共通の処理で書き込む)
                                        if (ram_read.ready) begin
                                            // 待機状態に遷移
                                            ram_read_state <= IDLE;
                                            // 実行状態をオフ
                                            ram_read.valid <= 1'b0;
                                        end
                                    end

                                    // その他
                                    default: begin
                                        is_halted <= 1'b1;
                                    end
                                endcase
                            end

                            // メモリ書き込み(WMは番地をそのまま，WMRはレジスタ相対で指定する)
                            WM, WMR: begin
                                unique case(ram_write_state)
                                    // 待機
                                    IDLE: begin
                                        request_ram_write(mask_r, rs2_val);
                                    end

                                    // メモリ書き込み実行
                                    EXECUTE: begin
                                        // 書き込みが完了したなら
                                        if (ram_write.ready) begin
                                            // 待機状態に遷移
                                            ram_write_state <= IDLE;
                                            // 実行状態をオフ
                                            ram_write.valid <= 1'b0;
                                        end
                                    end

                                    // その他
                                    default: begin
                                        is_halted <= 1'b1;
                                    end
                                endcase
                            end
                            // バースト転送はコマンドだけ用意されているが実装予定なし
                            // メモリ読み込み(バースト)
                            BRM: begin
                                is_halted <= 1'b1;
                            end
                            // メモリ書き込み(バースト)
                            BWM: begin
                                is_halted <= 1'b1;
                            end

                            default: begin
                                is_halted <= 1'b1;
                            end
                        endcase
                    end

                    default: begin
                        is_halted <= 1'b1;
                    end
                endcase
            end

            // ===== 実行段: 完了した命令の結果の書き込み =====

            // 2本目のパイプラインの命令の結果を，確認段にいる後の命令が次のサイクルに実行段で演算する前に受け取れるよう，
            // また次のサイクルにレジスタへ書き込めるよう保持する
            // 次のサイクルに書き込むかを，このサイクルに2本目の命令が完了したかで毎サイクル更新する．
            // 完了しなければ，書き込みを終えた次のサイクルからは書き込まない
            ex2_write_pending <= ex2_completes;
            // 2本目の命令が完了したときだけ，結果と書き込み先を取り込む
            if (ex2_completes) begin
                ex2_alu_result_r <= ex2_write_value;
                ex2_pending_addr <= ex2_rd_addr_r;
            end
            // 複数サイクルかけて得た結果を書き込む
            if (late_write_valid) begin
                register[late_write_addr] <= late_write_value;
            end
            // 割り算の余りを書き込む．商と同じ番地を指定された場合は，後から代入する余りが残る
            if (remainder_write_valid) begin
                register[remainder_write_addr] <= remainder_write_value;
            end
            // 1本目のパイプラインの1サイクルで完了する命令の結果を書き込み，次の命令が受け取れるよう保持する．
            // レジスタへの他の代入より後に置くのは，後に置いた代入ほど，書き込む値を選ぶ回路のうちレジスタに近い側で選ばれるため．
            // この結果は演算回路を経て他の書き込む値より遅く届くため，レジスタの直前で選ばせて経路を短くする．
            // このサイクルに完了する他の命令とは書き込み先が重ならないため，置く順序で書き込まれる値は変わらない
            if (ex_alu_write) begin
                register[rd_addr_r] <= write_value;
                ex1_alu_result_r <= write_value;
            end
            // UARTのレジスタへ書き込んだ指示や通知を，次のサイクルに橋渡し回路へ1サイクルだけ渡す
            // 送信の指示
            uart_tx_push <= uart_write && uart_write_value[UART_TX_REQUEST];
            // 送信するデータ
            uart_tx_data <= uart_write_value[UART_TX_DATA_LSB +: 8];
            // 読み終えた通知
            uart_rx_pop <= uart_write && uart_write_value[UART_RX_POP];
            // UARTのレジスタへ書き込んだ次のサイクルであることを控える
            uart_settling <= uart_write;
            // 実行段の1本目・2本目のパイプラインに命令が入っているかを更新する
            // 実行できる命令を受け取れば入り，2本目には同時実行する場合だけ入る
            // (分岐・ジャンプで後の命令を捨てる場合は，同じサイクルに受け取った命令も2命令とも捨てるため除く)
            if (dispatch && check_executable1 && !ex_redirects) begin
                ex_occupied <= 1'b1;
                ex2_occupied <= check_pair;
            end
            // 受け取らずに命令が完了すれば空く(後の命令を捨てる場合もここに来る)
            else if (ex_completes) begin
                ex_occupied <= 1'b0;
                ex2_occupied <= 1'b0;
            end

            // ===== 例外と割り込みの処理 =====
            // 例外を検出したら，カーネルモードなら停止し，ユーザーモードなら例外ハンドラへ飛ぶ．ユーザーモードで割り込み周期が0以外のときに割り込みが保留中なら，パイプラインが空になった時点で割り込みハンドラへ飛ぶ．
            // 例外ハンドラ・割り込みハンドラへ飛ぶ処理は，取得段の飛び先・命令キュー・実行段など，ここより前で代入した値を書き換えるため，それらの代入より後に置く
            // カーネルモードで起きた例外はOS自身の不具合のため，動作を保証できず停止する
            if (kernel_mode) begin
                // 2つに分けて検出した例外のどちらかを検出したら停止する
                if (
                    // カーネルモードのメモリの例外を検出した
                    kernel_mem_exception_detected
                    // または，それ以外の例外を検出した
                    || other_exception_detected
                ) begin
                    is_halted <= 1'b1;
                end
            end
            // ユーザーモードで起きた例外は，例外ハンドラへ飛んでOSへ処理を移す
            // (カーネルモードのメモリの例外はユーザーモードでは検出しないため，それ以外の例外だけで判定する)
            else if (other_exception_detected) begin
                jump_to_exception_handler();
            end
            // ユーザーモードで割り込み周期が0以外のときに，割り込みが保留中のままパイプラインが空になったら，割り込みハンドラへ飛んでOSへ処理を移す
            // (割り込みハンドラへ飛ぶのはパイプラインが空のときで，そのときは取得段の例外を除いているため，例外と同時には起きない)
            else if (interrupt_jump) begin
                jump_to_interrupt_handler();
            end

            // ===== タイマー =====
            // 割り込みハンドラへ飛ぶ処理が保留中の割り込みを取り消しても，同じサイクルでタイマーが割り込み周期に達したら割り込みを保留中にするため，例外と割り込みの処理より後に置く

            // TCOUNTと保留中の割り込みを，TCOUNTへ書き込むかと，TINTERVAL・TCOUNTの今の値に応じて更新する
            // TCOUNTへ書き込むなら，保留中の割り込みを取り消す
            // (TCOUNTへはここで代入しないため，命令による書き込みが残り，次のサイクルから書き込んだ値で数える)
            if (tcount_write) begin
                interrupt_pending <= 1'b0;
            end
            // TINTERVALが0以外なら数える(0の間は，数えずにTCOUNTの値を保つ)
            else if (register[TINTERVAL_ADDR] != '0) begin
                // このサイクルでタイマーが割り込み周期に達するなら，0から数え直し，割り込みを保留中にする
                // (割り込み周期−1以上で判定し，割り込み周期以上の値をTCOUNTへ書き込んだ場合と，割り込み周期をTCOUNTより小さくした場合も，次のサイクルに割り込みを保留中にする)
                if (register[TCOUNT_ADDR] >= register[TINTERVAL_ADDR] - 1) begin
                    register[TCOUNT_ADDR] <= '0;
                    interrupt_pending     <= 1'b1;
                end
                // それ以外は，数え進める
                else begin
                    register[TCOUNT_ADDR] <= register[TCOUNT_ADDR] + 1;
                end
            end

            // ===== 実行段: 実行段の命令の番地と分岐の飛び先 =====

            // 確認段から命令を受け取る場合は，その命令の番地と分岐の飛び先を求める(実行できない命令でも同じく更新する)
            if (dispatch) begin
                // 受け取る命令の番地
                ex_pc <= queue_pc[0];
                // 受け取る命令が分岐の場合の飛び先．分岐以外の命令では使われない
                branch_target_r <= queue_pc[0] + command_next1.imm[31:0];
            end

            // ===== IOからレジスタへの取り込み・使わないビットの0固定 =====
            // 同じクロックで同じ変数へ複数のノンブロッキング代入を行うと，代入する値はどれも代入前の値から求まるが，
            // 変数に残るのは後に実行した代入の値になる．この性質を使い，以下の代入は命令による書き込みより後に置いている．
            // これにより，命令が同じサイクルに書き込んでも，ピンの値や周辺回路の状態を写すビットには以下で取り込む値が残り，使わないビットは0になる

            // タクトスイッチ・DIPスイッチは同期化後の値で，ピンの値が届くまでこの1段と合わせて3サイクルかかる
            register[BTN_ADDR] <= {4'b0, btn_sync[1]};
            register[SW_ADDR] <= {6'b0, sw_sync[1]};
            // Arduino SPIのMISOビットと，EthernetモジュールのINTn・MISOビットは外部ピンを毎サイクル取り込む
            // 取り込むのは同期化後の値で，ピンの値が届くまでこの1段と合わせて3サイクルかかる
            register[SPI_ADDR][3] <= miso_sync[1];
            register[AR8_13_ADDR][0] <= eth_intn_sync[1];
            register[AR8_13_ADDR][4] <= eth_miso_sync[1];
            // AR_SPI・AR8_13のピンへ出力するビットには，ここでは触れない
            // 命令が書き込んだ値をそのまま保持するため
            // UARTの橋渡し回路の状態を毎サイクル取り込む
            // - 受信バッファの先頭のバイト: 橋渡し回路が示す値をそのまま取り込む
            // - 受信したバイトがあるか・送信バッファに空きがあるか: 指示や通知を書き込んだサイクルとその次のサイクルは0とし，それ以外のサイクルは橋渡し回路が示す値を取り込む
            //   その2サイクルには指示や通知を反映する前の状態が届き，そのまま写すと取り出したバイトをもう一度取り出したり，満杯の送信バッファへ入れたりするため
            // 受信バッファの先頭のバイト
            register[UART_ADDR][UART_RX_HEAD_LSB +: 8] <= uart_rx_head;
            // 受信したバイトがあるか
            register[UART_ADDR][UART_RX_NOT_EMPTY] <=
                // 橋渡し回路が，受信したバイトがあると示している
                uart_rx_not_empty
                // かつ，指示や通知を書き込んだサイクルではない
                && !uart_write
                // かつ，指示や通知を書き込んだ次のサイクルではない
                && !uart_settling;
            // 送信バッファに空きがあるか
            register[UART_ADDR][UART_TX_NOT_FULL] <=
                // 橋渡し回路が，送信バッファに空きがあると示している
                uart_tx_not_full
                // かつ，指示や通知を書き込んだサイクルではない
                && !uart_write
                // かつ，指示や通知を書き込んだ次のサイクルではない
                && !uart_settling;

            // 各レジスタの使わないビットは，命令が書き込んだ値によらず毎サイクル0にする
            // 0のまま変わらないビットとして，合成でフリップフロップを削除させるため
            for (int i = 0; i <= REGISTER_MAX_ADDR; i++) begin
                for (int b = 0; b < $bits(register_t); b++) begin
                    // 関数の戻り値には直接ビットを指定できないため，そのビットを最下位へずらして取り出す
                    if (((used_bits(i) >> b) & 1) == 0) begin
                        register[i][b] <= 1'b0;
                    end
                end
            end
        end
    end
endmodule
