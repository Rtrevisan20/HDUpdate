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
unit HDUpdate.Core.Interfaces;

interface

uses
  HDUpdate.Core.Commons,
  HDUpdate.Core.Types,
  IdComponent,
  System.Net.HttpClient,
  System.SysUtils;

type

  IUpdateModel = interface
    ['{6C6B4485-4762-4E1E-9F49-C9F903691346}']
    procedure Cancel;
  end;

  IUpdateView = interface
    ['{D04D4A90-A5A5-49F7-A260-312F76938EAA}']
    procedure SetVersion      (const Value: string);
    procedure SetTitulo       (const Value: string = '');
    procedure SetStatus       (const Value: string);
    procedure SetPngResource  (const Value: string);
    procedure SetModel        (Model: IUpdateModel);
    procedure SetUpdateState  (Value: TUpdateState);
    procedure SetUpdateLog    (aLog: string);

    procedure ShowMessage     (Message: string);
    function  ShowErrorMessage(Message: string): Boolean;
    procedure ShowMessageError(Message: string);
    procedure Progress        (Progress, Length: Integer);
    procedure Close;
    procedure Show;
    // Item 9.16: textos estaticos do form (.fmx) localizados via consts
    procedure SetCancelText (const Value: string);
    procedure SetWaitingText(const Value: string);
    // properties

    property UpdateLog:   string write SetUpdateLog;
    property Version:     string write SetVersion;
    property Status:      string write SetStatus;
    property Titulo:      string write SetTitulo;
    property PngResource: string write SetPngResource;
    property Model: IUpdateModel write SetModel;
    property State: TUpdateState write SetUpdateState;
    property CancelText:  string write SetCancelText;
    property WaitingText: string write SetWaitingText;
  end;

  IModelCheck = interface
    ['{83B7058C-A3CF-4B69-A82B-D45A6B04D3BA}']
    (*=================================================================*)
    procedure UpdateCheckProc(aVersion: TFileVersion; aUpdateCheckProc: TUpdateCheckResultProc);
    function  GetVersionUpdate     : TFileVersion;
    function  CheckUpdate          : boolean;
    // True = a ultima checagem nao conseguiu consultar o servidor
    function  CheckFailed          : boolean;
    // Ultimas versoes em JSON; [] no modo classico. Consulta o servidor: use em thread
    function  GetReleasesJSON(ACount: Integer) : string;
    // Novidades da versao aberta em JSON, ou '' se nao ha o que mostrar
    function  GetWhatsNewJSON      : string;
    function UpdateInfo : TUpdateInfo;
    (*=================================================================*)

    function ActualVersion        (aActualVersion : TFileVersion)     : IModelCheck;
    function GitAuth              (aGitAuth       : Boolean = False)  : IModelCheck;
    function IniKeyName           (aIniKeyName    : String)           : IModelCheck;
    function GitToken             (aGitToken      : String)           : IModelCheck;
    function GitRepo              (aGitRepo       : String)           : IModelCheck;
    function GitUserName          (aGitUserName   : String)           : IModelCheck;
    function GitIni               (aGitIni        : String)           : IModelCheck;
    function RootPath             (aRootPath      : String)           : IModelCheck;
    function Titulo               (aTitulo        : String = '')      : IModelCheck;
    function PngResource          (aPngResource   : String)           : IModelCheck;
    function ExtractNames         (aExtractNames  : TStringArray)     : IModelCheck;
    function ExeUpdateApp         (aExeUpdateApp  : string= 'Update.exe'): IModelCheck;
    function KillTaskApp          (aKillTaskApp   : TFileName)        : IModelCheck;
    function UseReleases          (aValue         : Boolean = False)  : IModelCheck;
    function RequireAssetHash     (aValue         : Boolean = False)  : IModelCheck;
    function ReleaseAssetName     (aName          : string)           : IModelCheck;
    function VerifyExtractedFiles (aValue         : Boolean = False)  : IModelCheck;
    function AssetType            (aValue         : TAssetType = TAssetType.atAuto): IModelCheck;
    function AppId                (aAppId         : string)           : IModelCheck;
    function PublicKeys           (aPublicKeys    : TStringArray)     : IModelCheck;

  end;

implementation

end.

