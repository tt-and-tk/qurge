@echo off
rem ディレクトリを仮想ドライブ(substコマンドでディレクトリに割り当てたドライブ文字)に割り当て，そのドライブの直下をカレントディレクトリとしてコマンドを実行する．
rem 使い方: run_on_virtual_drive.bat <割り当てるディレクトリ> "<実行するコマンド>"
rem 終了コードは，実行したコマンドの終了コードとする．仮想ドライブに割り当てられなかった場合は1とする．
rem 短いパスで実行するのは，ディレクトリの絶対パスが長いと，VivadoやFSBLのビルドが作るファイルの絶対パスがWindowsの上限(260文字)を超えて失敗するため．
rem ジャンクションで短いパスを作らないのは，Vivadoがジャンクションをたどった先の絶対パスでファイルを扱うため．
rem 同じディレクトリを割り当てたドライブが既にあれば，それを使い，終わっても外さない．
rem 新たに割り当てた場合は，コマンドが失敗しても終了前に外す．
rem
rem このファイルはShift_JIS・改行CRLFで保存する．
rem コマンドプロンプトは，このファイルを実行中のコードページ(日本語環境では932)で読むため．
rem UTF-8で保存したり改行をLFだけにしたりすると，日本語を含む行の区切りを誤って読む．
rem その結果，コメントの途中をコマンドとして実行してしまう．
setlocal

set "target_dir=%~f1"                  & rem 割り当てるディレクトリ(絶対パス)
set "command_line=%~2"                 & rem 実行するコマンド
set "drive="                           & rem 使うドライブ(例: Z:)
set "mapped_entry="                    & rem 同じディレクトリを割り当て済みのドライブの，substの出力での表記(例: Z:\:)
set "own_drive=0"                      & rem このファイルが割り当てたドライブか(1なら終了前に外す)
set "exit_code=1"                      & rem このファイルの終了コード．コマンドを実行するまでは失敗としておく

rem 割り当て済みのドライブを，substの出力(1行に「Z:\: => C:\...」の形で1つ)から探す
for /f "tokens=1,2,*" %%a in ('subst') do if /i "%%c"=="%target_dir%" set "mapped_entry=%%a"
if defined mapped_entry set "drive=%mapped_entry:~0,2%"

rem 割り当て済みのドライブが無ければ，Zから順に空いているドライブ文字を探して割り当てる(使用中の文字ではsubstが失敗する)
if not defined drive for %%d in (Z Y X W V U T S R Q P O N M L K J I H G F E D) do if not defined drive subst %%d: "%target_dir%" >nul 2>&1 && set "drive=%%d:" && set "own_drive=1"
rem 割り当てられなければ，コマンドを実行せずに終える
if not defined drive goto no_drive

rem 仮想ドライブの直下へ移動してコマンドを実行する
pushd %drive%\
call %command_line%
set "exit_code=%errorlevel%"
popd

rem このファイルが割り当てたドライブなら外す
if "%own_drive%"=="1" subst %drive% /D
goto finish

:no_drive
rem 割り当てられなかったことを表示する(かっこのブロックの中に書かないのは，パスに")"を含むとブロックがそこで閉じるため)
echo 仮想ドライブに割り当てられませんでした: %target_dir%

:finish
endlocal & exit /b %exit_code%