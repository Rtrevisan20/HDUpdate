(*
***********************************************************************
  HDUpdate v0.0.1
***********************
  Por Renato Trevisan
***********************
  Proposta: Fazer atualizações automatizadas usando a API do GitHub.
***********************************************************************
MIT License

Copyright (c) 2024 Renato Trevisan

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
*)
unit HDUpdate.View.Utils;

interface

uses
  HDMessageDlg.Interfaces,
  HDUpdate.Core.Types;

procedure FMXUpdate(const UpdateInfo: TUpdateInfo);
procedure FMXUpdateFromFile(const UpdateInfo: TUpdateInfo; FileName: string);
// Mensagem com os botoes no idioma escolhido em .Language()
function NewMessageDlg: IHDMessageDlg;

implementation

uses
  HDMessageDlg,
  HDUpdate.Language.Consts.Factory,
  HDUpdate.View.Update.Thread,
  System.SysUtils;

// Nao usa THDMessageDlg.DefaultLanguage: ele mudaria tambem as mensagens do proprio app
function NewMessageDlg: IHDMessageDlg;
begin
  Result := THDMessageDlg.New;
  if SameText(TFactoryConsts.Global.GetLanguage, 'en-US') then
    Result.MsgLanguage(lgEnglish)
  else
    Result.MsgLanguage(lgPortuguese);
end;

procedure FMXUpdate(const UpdateInfo: TUpdateInfo);
begin
  TFmxUpdateThread.Create(UpdateInfo).Update;
end;

procedure FMXUpdateFromFile(const UpdateInfo: TUpdateInfo; FileName: string);
begin
  TFmxUpdateThread.Create(UpdateInfo).UpdateFromFile(FileName);
end;

end.
