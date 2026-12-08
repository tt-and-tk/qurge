@echo off
rem Vivadoのプロジェクト(mypc.xpr)を合成・実装し，ビットストリームを作る．
rem 自作HDLやROMの内容を変えるたびに実行する．毎回すべての合成と実装をやり直す(理由はmake_bitstream.tclに書く)．
rem 終了コードは，ビットストリームを作れたら0，作れなかったら1，作れたがタイミング違反があれば2とする．
rem 同じプロジェクトをVivadoのGUIで開いている間は実行しない(Vivadoは同時に開かれていることを検出せず，両方が同じファイルを書き換えうるため)．
rem Vivadoのbinディレクトリ(vivado)にPATHが通っている必要がある．
rem 作ったビットストリームは，リポジトリ直下のmypc.runs\impl_1\top_wrapper.bit(Git管理外)に出力される．
rem 作り始める前に前回のビットストリームを消す(作れなかったときに，前回のビットストリームでBOOT.BINを作らないため)．
rem ダブルクリックで実行した場合は，結果を読めるよう，ウィンドウが閉じる前にキー入力を待つ．
rem
rem このファイルはShift_JIS・改行CRLFで保存する．
rem コマンドプロンプトは，このファイルを実行中のコードページ(日本語環境では932)で読むため．
rem UTF-8で保存したり改行をLFだけにしたりすると，日本語を含む行の区切りを誤って読む．
rem その結果，コメントの途中をコマンドとして実行してしまう．
setlocal

set "boot_dir=%~dp0"                                             & rem このファイルのあるディレクトリ(末尾に\が付く)
set "root_dir=%boot_dir%..\.."                                   & rem リポジトリ直下
set "bitstream_file=%root_dir%\mypc.runs\impl_1\top_wrapper.bit" & rem 作るビットストリーム(Git管理外)
set "exit_code=1"                                                & rem このファイルの終了コード．ビットストリームを作り終えるまでは失敗としておく
set "own_window=0"                                               & rem このファイルを実行するためだけに開いたウィンドウか(1なら終了前にキー入力を待つ)

rem コマンドプロンプトの起動時のコマンドラインにこのファイルのパスが含まれるかを調べ，含まれればダブルクリックで実行したとみなす．
rem ダブルクリックで実行すると，このファイルのパスを含むコマンドラインでコマンドプロンプトが起動される．
rem 開いているコマンドプロンプトから実行した場合は，コマンドラインにこのファイルのパスが含まれない．
rem findをフルパスで呼ぶのは，PATHの並びによっては同名の別のコマンドが呼ばれるため．
echo %cmdcmdline% | "%SystemRoot%\System32\find.exe" /i "%~0" >nul
if not errorlevel 1 set "own_window=1"

rem 前回のビットストリームがあれば消し，消せなければ失敗として終える
if exist "%bitstream_file%" del /f /q "%bitstream_file%"
if exist "%bitstream_file%" goto not_removed

rem リポジトリ直下を仮想ドライブに割り当て，ビットストリームを作る(Tclのスクリプトは，リポジトリ直下からの相対パスでファイルを扱う)
call "%boot_dir%run_on_virtual_drive.bat" "%root_dir%" "vivado -mode batch -nojournal -nolog -source mypc.srcs\boot\make_bitstream.tcl"
set "exit_code=%errorlevel%"
goto finish

:not_removed
rem 消せなかったことを表示する(かっこのブロックの中に書かないのは，パスに")"を含むとブロックがそこで閉じるため)
echo 前回のビットストリームを消せませんでした: %bitstream_file%

:finish
rem このファイルのために開いたウィンドウなら，閉じる前に結果を読めるようキー入力を待つ
if "%own_window%"=="1" pause

endlocal & exit /b %exit_code%