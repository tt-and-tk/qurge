@echo off
rem FSBLとビットストリームをまとめて，SDカードから起動するためのBOOT.BINを作る．
rem 実行前に，make_bitstream.batでビットストリームを，make_fsbl.batでFSBLを作っておく．
rem ビットストリームを作り直すたびに，このファイルだけを実行し直せばよい(FSBLは作り直さなくてよい)．
rem Vivadoのbinディレクトリ(bootgen)にPATHが通っている必要がある．
rem 作ったBOOT.BINは，リポジトリ直下のmypc.boot\BOOT.BIN(Git管理外)に出力される．
rem 作り始める前に前回のBOOT.BINを消す(作れなかったときに，前回のBOOT.BINをSDカードに置かないため)．
rem ダブルクリックで実行した場合は，結果を読めるよう，ウィンドウが閉じる前にキー入力を待つ．
rem
rem このファイルはShift_JIS・改行CRLFで保存する．
rem コマンドプロンプトは，このファイルを実行中のコードページ(日本語環境では932)で読むため．
rem UTF-8で保存したり改行をLFだけにしたりすると，日本語を含む行の区切りを誤って読む．
rem その結果，コメントの途中をコマンドとして実行してしまう．
setlocal

set "boot_dir=%~dp0"                   & rem このファイルのあるディレクトリ(末尾に\が付く)
set "root_dir=%boot_dir%..\.."         & rem リポジトリ直下
set "out_dir=%root_dir%\mypc.boot"     & rem 出力先(Git管理外)
set "boot_bin_file=%out_dir%\BOOT.BIN" & rem 作るBOOT.BIN
set "exit_code=1"                      & rem このファイルの終了コード．BOOT.BINを作り終えるまでは失敗としておく
set "own_window=0"                     & rem このファイルを実行するためだけに開いたウィンドウか(1なら終了前にキー入力を待つ)

rem コマンドプロンプトの起動時のコマンドラインにこのファイルのパスが含まれるかを調べ，含まれればダブルクリックで実行したとみなす．
rem ダブルクリックで実行すると，このファイルのパスを含むコマンドラインでコマンドプロンプトが起動される．
rem 開いているコマンドプロンプトから実行した場合は，コマンドラインにこのファイルのパスが含まれない．
rem findをフルパスで呼ぶのは，PATHの並びによっては同名の別のコマンドが呼ばれるため．
echo %cmdcmdline% | "%SystemRoot%\System32\find.exe" /i "%~0" >nul
if not errorlevel 1 set "own_window=1"

rem 前回のBOOT.BINがあれば消し，消せなければ失敗として終える
if exist "%boot_bin_file%" del /f /q "%boot_bin_file%"
if exist "%boot_bin_file%" goto not_removed

rem 出力先のディレクトリが無ければ作る
if not exist "%out_dir%" mkdir "%out_dir%"

rem リポジトリ直下を仮想ドライブに割り当て，FSBLとビットストリームをまとめてBOOT.BINを作る
rem BOOT.BINの構成のファイルは，リポジトリ直下からの相対パスでFSBLとビットストリームを指す
call "%boot_dir%run_on_virtual_drive.bat" "%root_dir%" "bootgen -arch zynq -image mypc.srcs\boot\boot.bif -o mypc.boot\BOOT.BIN"
if errorlevel 1 goto finish
set "exit_code=0"
goto finish

:not_removed
rem 消せなかったことを表示する(かっこのブロックの中に書かないのは，パスに")"を含むとブロックがそこで閉じるため)
echo 前回のBOOT.BINを消せませんでした: %boot_bin_file%

:finish
rem このファイルのために開いたウィンドウなら，閉じる前に結果を読めるようキー入力を待つ
if "%own_window%"=="1" pause

endlocal & exit /b %exit_code%