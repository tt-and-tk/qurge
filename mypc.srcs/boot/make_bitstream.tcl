# Vivadoのプロジェクトを合成・実装し，ビットストリームを作る
# 実行の仕方: Vivadoのバッチモードで，リポジトリ直下をカレントディレクトリとして実行する(make_bitstream.batから呼ばれる)
# 作成するもの: mypc.runs/impl_1/top_wrapper.bit
# 終了コード: ビットストリームを作れたら0，作れなかったら1，作れたがタイミング違反があれば2

# プロジェクトを開く(合成・実装を起動するため，読み取り専用にはしない)
open_project mypc.xpr

# 自作HDLのポート(入出力)の変更がブロックダイアグラムへ反映済みかを調べ，未反映なら失敗として終える
# 未反映のまま合成すると，ブロックダイアグラムが持つ古いポートの定義で合成され，エラーにならない
# 反映済みかは，ブロックダイアグラムを開いた後でないとVivadoが判定しない
open_bd_design [get_files top.bd]
if {[string match "*Stale module reference*" [report_ip_status -return_string]]} {
    puts "ERROR: the module reference in the block design is stale. Refresh it (Refresh Changed Modules in the GUI, or update_module_reference) and commit the block design."
    close_project
    exit 1
}

# ブロックダイアグラムの出力生成物(IPのHDL・ラッパーなど)を作る(作成済みなら作り直されない)
generate_target all [get_files top.bd]

# すべての合成をリセットし，続く実装もやり直させる
# 自作HDLを取り込んだブロック(モジュール参照)は，HDLを変えてもVivadoが前回の合成結果を最新とみなすため，毎回やり直させる
# 変更を検出するupdate_module_referenceを使わないのは，ブロックダイアグラムのip_revisionを毎回書き換えるため
reset_runs [get_runs -filter {IS_SYNTHESIS}]

set impl_run [get_runs impl_1]                     ;# 実装のrun

# 合成から実装のビットストリームの書き出しまでを，プロセッサの数だけ並列に起動する
launch_runs $impl_run -to_step write_bitstream -jobs $::env(NUMBER_OF_PROCESSORS)

# 起動した処理が終わるのを待つ
wait_on_run $impl_run

# ビットストリームの書き出しまで終わらなかった場合は，失敗として終える
if {[get_property PROGRESS $impl_run] ne "100%"} {
    puts "ERROR: impl_1 did not finish ([get_property STATUS $impl_run]). See runme.log in each run directory under mypc.runs/."
    close_project
    exit 1
}

set setup_slack [get_property STATS.WNS $impl_run]  ;# セットアップの最悪スラック(ns)
set hold_slack [get_property STATS.WHS $impl_run]   ;# ホールドの最悪スラック(ns)
set pulse_slack [get_property STATS.TPWS $impl_run] ;# パルス幅の負のスラックの合計(ns．違反が無ければ0)

# タイミング違反があれば，ビットストリームを残したまま終了コード2で終える
# ビットストリームを消さないのは，違反の解消を後回しにして動作を確かめる場合があるため
set setup_violated [expr {$setup_slack < 0}]       ;# セットアップの違反がある
set hold_violated [expr {$hold_slack < 0}]         ;# ホールドの違反がある
set pulse_violated [expr {$pulse_slack < 0}]       ;# パルス幅の違反がある
if {$setup_violated || $hold_violated || $pulse_violated} {
    puts "WARNING: timing violation. Bitstream: mypc.runs/impl_1/top_wrapper.bit (WNS=$setup_slack, WHS=$hold_slack, TPWS=$pulse_slack)"
    close_project
    exit 2
}

puts "Bitstream: mypc.runs/impl_1/top_wrapper.bit (WNS=$setup_slack, WHS=$hold_slack, TPWS=$pulse_slack)"
close_project
