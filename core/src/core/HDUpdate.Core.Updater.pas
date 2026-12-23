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
unit HDUpdate.Core.Updater;

interface

uses
  HDUpdate.Core.Commons,
  HDUpdate.Core.Interfaces,
  HDUpdate.Internet.Interfaces,
  HDUpdate.Language.Interfaces,
  HDUpdate.Core.Types,
  System.Classes,
  System.Generics.Collections,
  System.IniFiles,
  System.SyncObjs,
  WinApi.Windows,
  System.SysUtils,
  System.Zip;

type
  TUpdater = class(TInterfacedPersistent, IUpdateModel)
  private
    FLaunchUpdateApp: TFileName; // Adicionado por renato trevisan dia 10/06/2024 16:42:20
    FUpdateURL      : string;
    FExtractNames   : TStringArray;
    FIsAbort        : Boolean;
    FRootPath       : string;
    FUpdateFile     : string;
    // Item 9.5: nome real do asset baixado (Samples.exe / Client.zip)
    FUpdateFileName : string;
    FInternet       : IModelInternet;
    FUseReleases      : Boolean;
    FReleaseAssetName : string;
    FVersionAtual     : TFileVersion;
    FRolledBackFiles: TStringList;  // lista de arquivos renomeados para .old (rollback)
    FVerifyExtracted  : Boolean;    // validar hash dos arquivos extraidos via manifest.json
    FAssetType        : TAssetType; // atZip, atExe, atAuto
    FKillTaskApp      : TFileName;
    FRestartApp       : Boolean;
    FIsExe            : Boolean; // True se for um .exe False se for .zip
    FRequireAssetHash : Boolean;
    FExpectedAssetSHA256 : string;
  protected
    FView   : IUpdateView;
    FConsts : IFactoryConsts;
    // Internal routlines
    procedure SyncView(Proc: TThreadProcedure);          // perfect
    procedure SyncShowView;                              // perfect
    procedure SyncCloseView;                             // perfect
    function  SyncErrorMessage(Text: string): Boolean;   // perfect
    procedure SyncMessageError(Text: string);            // perfect
    function  GetUpdateFileName: string;                 // perfect
    function  ExtractAll(AStrins: TStringArray): Boolean;
    // ... routlines
    function  DoUpdate        : TUpdateResult; virtual;  // perfect
    function  GetDownloadInfo : Boolean; virtual;        // perfect
    function  Download        : Boolean; virtual;        // perfect
    function  Unpacking       : Boolean; virtual;        // perfect
    function  ExtractPackage(const AFileName: string): Boolean;
    function  IsRequestedFile(const AName: string): Boolean;
    function  ReadManifest(AZip: TZipFile): string;
    function  VerifyExtracted(AExtracted: TStrings; const AManifest: string; AAll: Boolean): Boolean;
    procedure RollbackFiles;
    procedure DeleteFiles;                               // perfect
    procedure Done; virtual;                             // perfect
    function  LaunchApp(const AFileName: string): Boolean; virtual;
    procedure CleanOldFiles;                             // Item 9: limpeza de .old
    function  RunInstaller(const AFileName: string): Boolean; // Item 10: roda instalador .exe
    { IUpdateModel }
    procedure Cancel; virtual;                           // perfect
  public
    constructor Create(View: IUpdateView; UpdateInfo: TUpdateInfo); virtual;
    destructor  Destroy; override;
    procedure   Update;
    procedure   UpdateFromFile(FileName: string);
    property    AssetType: TAssetType read FAssetType write FAssetType;
    property    RestartApp: Boolean read FRestartApp;
  end;

implementation

uses
  HDUpdate.Internet.Factory,
  HDUpdate.Language.Consts.Factory,
  HDUpdate.Core.Utils,
  System.Hash,
  System.JSON,
  System.IOUtils,
  WinApi.ShellAPI;

const
  cMANIFEST = 'manifest.json';

// 'sha256:ABC...' -> 'abc...'
function NormalizeSHA256(const AHash: string): string;
begin
  Result := AHash.Trim.ToLower;
  if Result.StartsWith('sha256:') then
    Result := Result.Substring(7);
end;

{$HINTS OFF}
function FileToOld(FileName: string): Boolean;
const
  Suffics = '.old';
begin
  if FileExists(FileName + Suffics) then
    if not System.SysUtils.DeleteFile(FileName + Suffics) then
      Exit(False);

  if FileExists(FileName) then
    if not RenameFile(FileName, FileName + Suffics) then
      Exit(False);

  Result := True;
end;
{$HINTS ON}

procedure TUpdater.Cancel;
begin
  FIsAbort := True;
end;

procedure TUpdater.SyncCloseView;
begin
  SyncView(
    procedure
    begin
      FView.Close;
    end);
end;

constructor TUpdater.Create(View: IUpdateView; UpdateInfo: TUpdateInfo);
var
  LLog: string;
begin
  FExpectedAssetSHA256 := '';
  FLaunchUpdateApp      := UpdateInfo.ExeUpdateApp; //adicionado por renato trevisan dia 10/06/2024 16:30:00

  FInternet             := TModelIternetFactory.New.Internet;
  FInternet.IniKeyName  := UpdateInfo.IniKeyName;
  FInternet.GitToken    := UpdateInfo.GitToken;
  FInternet.GitRepo     := UpdateInfo.GitRepo;
  FInternet.GitUserName := UpdateInfo.GitUserName;
  FInternet.GitIni      := UpdateInfo.GitIni;
  FInternet.GitAuth     := UpdateInfo.GitAuth;

  FExtractNames         := UpdateInfo.ExtractNames + [ExtractFileName(ParamStr(0))];
  FConsts               := TFactoryConsts.Global;
  FRolledBackFiles      := TStringList.Create;
  FVerifyExtracted      := UpdateInfo.VerifyExtractedFiles;
  FRequireAssetHash     := UpdateInfo.RequireAssetHash;
  FAssetType            := UpdateInfo.AssetType;
  FReleaseAssetName     := UpdateInfo.ReleaseAssetName;
  FKillTaskApp          := UpdateInfo.KillTaskApp;
  FRestartApp           := False;
  FUseReleases          := UpdateInfo.UseReleases;
  FVersionAtual         := UpdateInfo.ActualVersion;

  if UpdateInfo.RootPath.IsEmpty then
    FRootPath := IncludeTrailingPathDelimiter(ExtractFileDir(ParamStr(0)))
  else
    FRootPath := IncludeTrailingPathDelimiter(ExtractFileDir(ParamStr(0)) + PathDelim + UpdateInfo.RootPath);

  // Le o log do ini aqui, na thread de atualizacao: dentro do SyncView a requisicao
  // HTTP rodaria na thread principal e congelaria a interface.
  // Item 8: em modo Releases nao existe ini para ler.
  LLog := '';
  if not FUseReleases then
    LLog := FInternet.UpdateLog;

  // set View
  Self.FView := View;
  SyncView(
    procedure
    begin
      // set Model
      View.Model := Self;
      // Item 9.16: textos estaticos do form (.fmx) chumbados em pt-BR agora saem das consts
      View.CancelText  := FConsts.Consts.CancelButton;
      View.WaitingText := FConsts.Consts.WaitingMessage;
      // State
      View.State := TUpdateState.Waiting;
      // Description
      if UpdateInfo.Titulo <> '' then
        View.Titulo := UpdateInfo.Titulo
      else
        View.Titulo := FConsts.Consts.MsgTitle;
      // PngResource
      if UpdateInfo.PngResource <> '' then
        View.PngResource := UpdateInfo.PngResource;
      // Progress
      View.Progress(0, 1);
      // Status
      View.Status := FConsts.Consts.WaitingStatus;
      // Version (Item 9.16: fix de 'Versão: ' chumbado - usa a const localizada)
      View.Version := Format(FConsts.Consts.Version, [UpdateInfo.VersionUpdate]);
      // Descricao padrao localizada (o .fmx traz 'Estamos preparando...' chumbado em pt-BR)
      View.UpdateLog := FConsts.Consts.PreparingUpdate;
      if LLog <> '' then
        View.UpdateLog := LLog;
    end
  );
end;

procedure TUpdater.DeleteFiles;
var
  LUpdateFile: string;
begin
  LUpdateFile := GetUpdateFileName;
  if FileExists(LUpdateFile) then
    System.SysUtils.DeleteFile(LUpdateFile);
end;

destructor TUpdater.Destroy;
begin
  FreeAndNil(FRolledBackFiles);
  FView.Model := nil;
  inherited;
end;

function TUpdater.LaunchApp(const AFileName: string): Boolean;
begin
  Result := HDUpdate.Core.Utils.LaunchUpdateApp(AFileName, True);
end;

procedure TUpdater.Done;
var
  LLaunched: Boolean;
begin
  // 0. Avisa ANTES de abrir o novo executavel/instalador. A mensagem e modal: se o
  //    lancamento viesse primeiro, o instalador rodaria com este app ainda aberto
  //    (esperando o OK) e nao conseguiria sobrescrever o .exe em uso.
  SyncView(
    procedure
    begin
      FView.State := TUpdateState.Done;
      FView.Status := FConsts.Consts.DoneStatus;
      if FIsExe then
        FView.ShowMessage(FConsts.Consts.InstallerReady)
      else
        FView.ShowMessage(FConsts.Consts.DoneMessageRestart);
    end);

  // 1. Nao mata o proprio processo.
  //    - Se KillTaskApp aponta para o executavel em execucao, o encerramento e
  //      feito pela auto-terminacao (FRestartApp): Killtask por nome derrubaria o
  //      processo atual ANTES de lancar o instalador (o instalador nunca abria).
  //    - Se aponta para o arquivo que sera lancado, nao mata a instancia nova.
  if (FKillTaskApp <> '') and
     (not SameText(ExtractFileName(FKillTaskApp), ExtractFileName(ParamStr(0)))) and
     (not SameText(ExtractFileName(FKillTaskApp), ExtractFileName(FLaunchUpdateApp))) then
    HDUpdate.Core.Utils.Killtask(FKillTaskApp);

  // 2. Lanca a nova instancia / instalador; em seguida este app se encerra (FRestartApp)
  LLaunched := False;
  SyncView(
    procedure
    begin
      LLaunched := LaunchApp(FLaunchUpdateApp);
      if not LLaunched then
        FView.ShowMessageError(FConsts.Consts.LaunchError + FLaunchUpdateApp);
    end);

  // So encerra esta instancia se o lancamento deu certo: se falhou, mantem o app
  // aberto para o usuario ver a mensagem (antes fechava sem aviso).
  FRestartApp := LLaunched;
  // Limpa arquivos .old apos sucesso
  CleanOldFiles;
end;

procedure TUpdater.CleanOldFiles;
var
  LSearch: TSearchRec;
  LOldPath: string;
  LFindHandle: Integer;
begin
  LOldPath := FRootPath + '*.old';
  LFindHandle := FindFirst(LOldPath, faAnyFile, LSearch);
  try
    while LFindHandle = 0 do
    begin
      if (LSearch.Name <> '.') and (LSearch.Name <> '..') then
       System.SysUtils.DeleteFile(FRootPath + LSearch.Name);
       LFindHandle := FindNext(LSearch);
    end;
  finally
    FindClose(LSearch);
  end;
end;

function TUpdater.Download: Boolean;
var
  LFileName, LAssetHash, LExpected: string;
begin
  LExpected := NormalizeSHA256(FExpectedAssetSHA256);
  // Hash exigido, mas a API nao informou o digest: recusa antes de baixar.
  // O modo classico nao tem fonte de hash, por isso continua fora desta regra.
  if FRequireAssetHash and FUseReleases and (LExpected = '') then
  begin
    SyncMessageError(FConsts.Consts.HashUnavailable + FUpdateFileName);
    Exit(False);
  end;

  // View
  SyncView(
    procedure
    begin
      FView.State   := TUpdateState.Downloading;
      FView.Status  := FConsts.Consts.DownloadingStatus;
    end);

  try
    LFileName := GetUpdateFileName;
    // Item 9.5: garante a subpasta (Updates) quando o nome do asset coincide com o exe atual
    ForceDirectories(ExtractFileDir(LFileName));
    Result :=
      FInternet
       .DowloadFile(
        FUpdateURL,
        LFileName,
        procedure(Length, Progress: Int64; var Abort: Boolean)
        begin
          Abort := FIsAbort;
          // View
          SyncView(
            procedure
            begin
              FView.Progress(Progress, Length);
            end);
        end);

   if Result and FRequireAssetHash and (LExpected <> '') then
      begin
        LAssetHash := THashSHA2.GetHashStringFromFile(LFileName).ToLower;
        if not SameText(LAssetHash, LExpected) then
        begin
          try
            DeleteFile(LFileName);                                // nao deixa zip corrompido para tras
          except
          end;
          SyncMessageError(FConsts.Consts.HashInvalid + LAssetHash);
          Result := False;
        end;
      end;
  except
    Result := False;
  end;
end;

function TUpdater.ExtractAll(AStrins: TStringArray): Boolean;
const
  CExtractParameter = '&ALL';
var
  LStringList: TStringList;
begin
  LStringList := TStringList.Create;
  try
    LStringList.AddStrings(AStrins);
    Result := LStringList.IndexOf(CExtractParameter) >= 0;
  finally
    FreeAndNil(LStringList);
  end;
end;

function TUpdater.GetDownloadInfo: Boolean;
var
  FileVersion: TFileVersion;
  LRelease: TGitHubRelease;
  LAsset: TGitHubAsset;
  LAssetType: TAssetType;
  LUrl: string;
begin
  // View
  SyncView(
    procedure
    begin
      FView.State   := TUpdateState.Waiting;
      FView.Status  := FConsts.Consts.WaitingStatus;
    end);

  FUpdateFileName := '';

  if FUseReleases then
  begin
    if FInternet.GetLatestRelease(LRelease) then
    begin
      FileVersion := LRelease.GetVersion;
      SyncView(
        procedure
        begin
          FView.Version := Format(FConsts.Consts.Version, [FileVersion.ToString]);
        end);
      if FileVersion > FVersionAtual then
      begin
        LAssetType := FAssetType;
        if FInternet.GetReleaseAssetUrl(LRelease, FReleaseAssetName, LUrl, FExpectedAssetSHA256, LAssetType) then
        begin
          FUpdateURL := LUrl;
          // Item 9.5: usa o nome real do asset como nome do arquivo local
          LAsset := LRelease.FindAsset(FReleaseAssetName, LAssetType);
          if not LAsset.IsEmpty then
            FUpdateFileName := LAsset.Name;
          Result := True;
        end else
          Result := False;
      end else
        Result := False;
    end else
      Result := False;
  end else
  begin
    // Modo Classico usando o arquivo INI
    if FInternet.GetVersionUpdate(FileVersion) then
      SyncView(
        procedure
        begin
          FView.Version := Format(FConsts.Consts.Version, [FileVersion.ToString]);
        end);

    FUpdateURL := FInternet.GetURLUpdateINI;
    Result     := FUpdateURL <> '';
    if Result then
      // Item 9.7: nome do arquivo a partir da URL, sem query string (?token=...)
      FUpdateFileName := ExtractFileNameFromUrl(FUpdateURL);
  end;
end;

function TUpdater.SyncErrorMessage(Text: string): Boolean;
var
  R: Boolean;
begin
  SyncView(
    procedure
    begin
      R := FView.ShowErrorMessage(Text);
    end);

  Result := R;
end;

procedure TUpdater.SyncMessageError(Text: string);
begin
  SyncView(
    procedure
    begin
      FView.ShowMessageError(Text);
    end);
end;

procedure TUpdater.SyncShowView;
begin
  SyncView(
    procedure
    begin
      FView.Show;
    end);
end;

procedure TUpdater.SyncView(Proc: TThreadProcedure);
begin
  if FView <> nil then
    TThread.Synchronize(nil, Proc);
end;

// Item 10: detecta executavel pela extensao e, como fallback, pela assinatura PE ('MZ')
function IsExecutableFile(const AFileName: string): Boolean;
const
  CMagicMZ = $5A4D;
var
  LStream: TFileStream;
  LMagic : Word;
begin
  Result := False;
  if not FileExists(AFileName) then Exit;
  if SameText(ExtractFileExt(AFileName), '.exe') then Exit(True);

  LStream := TFileStream.Create(AFileName, fmOpenRead or fmShareDenyWrite);
  try
    if LStream.Size >= SizeOf(LMagic) then
    begin
      LStream.ReadBuffer(LMagic, SizeOf(LMagic));
      Result := LMagic = CMagicMZ;
    end;
  finally
    LStream.Free;
  end;
end;

function TUpdater.RunInstaller(const AFileName: string): Boolean;
var
  LExecInfo: TShellExecuteInfo;
begin
  Result := False;
  FillChar(LExecInfo, SizeOf(LExecInfo), 0);
  LExecInfo.cbSize := SizeOf(TShellExecuteInfo);
  LExecInfo.fMask := SEE_MASK_NOCLOSEPROCESS;
  LExecInfo.Wnd := 0;
  LExecInfo.lpVerb := 'open';
  LExecInfo.lpFile := PWideChar(UnicodeString(AFileName));
  // Executa normalmente (visivel) para o usuario acompanhar a instalacao
  LExecInfo.lpParameters := '';
  LExecInfo.nShow := SW_SHOW;
  if ShellExecuteEx(@LExecInfo) then
  begin
    // Aguarda o instalador terminar
    if LExecInfo.hProcess <> 0 then
    begin
      WaitForSingleObject(LExecInfo.hProcess, INFINITE);
      CloseHandle(LExecInfo.hProcess);
    end;
    Result := True;
  end;
end;

// Desfaz a extracao: remove o que foi extraido e devolve os originais (.old).
// Tudo que esta em FRolledBackFiles passou por FileToOld, entao o arquivo que
// existir com o nome final e novo e pode ser apagado.
procedure TUpdater.RollbackFiles;
var
  I: Integer;
  LFile: string;
begin
  for I := FRolledBackFiles.Count - 1 downto 0 do
  begin
    LFile := FRolledBackFiles[I];
    if FileExists(LFile) then
      System.SysUtils.DeleteFile(LFile);
    if FileExists(LFile + '.old') then
      RenameFile(LFile + '.old', LFile);
  end;
  FRolledBackFiles.Clear;
end;

// Le o manifest.json da raiz do zip direto em memoria ('' = zip sem manifest)
function TUpdater.ReadManifest(AZip: TZipFile): string;
var
  I: Integer;
  LStream: TStream;
  LHeader: TZipHeader;
  LBytes: TBytes;
begin
  Result := '';
  for I := 0 to AZip.FileCount - 1 do
    if SameText(AZip.FileName[I], cMANIFEST) then
    begin
      AZip.Read(I, LStream, LHeader);
      try
        LStream.Position := 0;
        SetLength(LBytes, LStream.Size);
        if LStream.Size > 0 then
          LStream.ReadBuffer(LBytes, Length(LBytes));
        Result := TEncoding.UTF8.GetString(LBytes);
        // Remove BOM, se houver (JSON gravado por WriteAllText(UTF8) traz BOM)
        if Result.StartsWith(Chr($FEFF)) then
          Result := Result.Substring(1);
      finally
        LStream.Free;
      end;
      Exit;
    end;
end;

// Confere os arquivos extraidos com o manifest. Arquivo extraido que nao esta no
// manifest reprova; com AAll, arquivo listado que nao veio no zip tambem reprova.
function TUpdater.VerifyExtracted(AExtracted: TStrings; const AManifest: string; AAll: Boolean): Boolean;
var
  LJson: TJSONValue;
  LFiles: TJSONObject;
  LPair: TJSONPair;
  LHashes: TDictionary<string, string>;
  LName, LExpected, LActual: string;
begin
  Result := False;
  LJson := TJSONObject.ParseJSONValue(AManifest);
  LHashes := TDictionary<string, string>.Create;
  try
    if not ((LJson is TJSONObject) and LJson.TryGetValue<TJSONObject>('files', LFiles)) then
    begin
      SyncMessageError(FConsts.Consts.HashUnavailable + cMANIFEST);
      Exit;
    end;

    for LPair in LFiles do
      LHashes.AddOrSetValue(NormalizeFileName(LPair.JsonString.Value).ToLower,
                            NormalizeSHA256(LPair.JsonValue.Value));

    for LName in AExtracted do
    begin
      if not LHashes.TryGetValue(LName.ToLower, LExpected) then
      begin
        SyncMessageError(FConsts.Consts.HashUnavailable + LName);
        Exit;
      end;
      LActual := THashSHA2.GetHashStringFromFile(FRootPath + LName);
      if not SameText(LActual, LExpected) then
      begin
        SyncMessageError(FConsts.Consts.HashInvalid + LActual);
        Exit;
      end;
    end;

    if AAll then
      for LName in LHashes.Keys do
        if AExtracted.IndexOf(LName) < 0 then
        begin
          SyncMessageError(FConsts.Consts.HashUnavailable + LName);
          Exit;
        end;
    Result := True;
  finally
    LHashes.Free;
    LJson.Free;
  end;
end;

// Extrai o zip. Em False ou excecao, quem chama (Unpacking) desfaz a extracao.
function TUpdater.ExtractPackage(const AFileName: string): Boolean;
var
  LZipFile: TZipFile;
  LExtracted: TStringList;
  LIndex: Integer;
  LName, LFullName, LManifest: string;
  LAll: Boolean;
begin
  LAll := ExtractAll(FExtractNames);
  LExtracted := TStringList.Create;
  LZipFile := TZipFile.Create;
  try
    LZipFile.Open(AFileName, TZipMode.zmRead);

    // Sem manifest a validacao pedida e impossivel: recusa antes de tocar nos arquivos
    if FVerifyExtracted then
    begin
      LManifest := ReadManifest(LZipFile);
      if LManifest = '' then
      begin
        SyncMessageError(FConsts.Consts.HashUnavailable + cMANIFEST);
        Exit(False);
      end;
    end;

    for LIndex := 0 to LZipFile.FileCount - 1 do
    begin
      LName := NormalizeFileName(LZipFile.FileName[LIndex]);
      if LAll or IsRequestedFile(LName) then
      begin
        LFullName := FRootPath + LName;
        // Entrada repetida no zip: um segundo FileToOld apagaria o .old original
        if FRolledBackFiles.IndexOf(LFullName) < 0 then
        begin
          if not FileToOld(LFullName) then
            Exit(False);
          FRolledBackFiles.Add(LFullName);
        end;
        LZipFile.Extract(LIndex, FRootPath);
        if not (LName.EndsWith(PathDelim) or SameText(LName, cMANIFEST)) then
          LExtracted.Add(LName);
      end;
      // View
      SyncView(
        procedure
        begin
          FView.Progress(LIndex, LZipFile.FileCount - 1);
        end);
    end;

    Result := (not FVerifyExtracted) or VerifyExtracted(LExtracted, LManifest, LAll);
  finally
    LZipFile.Free;
    LExtracted.Free;
  end;
end;

function TUpdater.IsRequestedFile(const AName: string): Boolean;
var
  LRequested: string;
begin
  for LRequested in FExtractNames do
    if SameText(LRequested, ExtractFileName(AName)) then
      Exit(True);
  Result := False;
end;

function TUpdater.Unpacking: Boolean;
var
  LFileName: string;
begin
  FRolledBackFiles.Clear;
  // View
  SyncView(
    procedure
    begin
      FView.State  := TUpdateState.Unpacking;
      FView.Status := FConsts.Consts.UnpackingStatus;
    end);

  LFileName := GetUpdateFileName;
  FIsExe := IsExecutableFile(LFileName);

  if FIsExe then
  begin
    // View
    SyncView(
      procedure
      begin
        FView.Status := FConsts.Consts.PreparingInstaller;
      end);
    FLaunchUpdateApp := LFileName;
    Exit(True);
  end;

  Result := False;
  try
    Result := ExtractPackage(LFileName);
  except
    on E: Exception do
      // Zip invalido ja e explicado por CorruptedFilesError; o resto (permissao,
      // disco cheio...) precisa do motivo real
      if not (E is EZipException) then
        SyncMessageError(E.Message);
  end;

  if not Result then
  begin
    RollbackFiles;
    // Item 9.7: descarta o pacote baixado (nao apaga arquivo informado pelo usuario)
    if FUpdateFile = '' then
      DeleteFiles;
  end;
end;

function TUpdater.DoUpdate: TUpdateResult;
begin
  // Obter informações se vai ser release ou classico com .ini
  if not GetDownloadInfo then
     if FIsAbort then
      Exit(TUpdateResult.Abort)
    else if SyncErrorMessage(FConsts.Consts.ConnectionError) then
      Exit(TUpdateResult.TryAgain)
    else
      Exit(TUpdateResult.Fail);

  // Download
  if not Download then
    if FIsAbort then
      Exit(TUpdateResult.Abort)
    else if SyncErrorMessage(FConsts.Consts.DownloadError) then
      Exit(TUpdateResult.TryAgain)
    else
      Exit(TUpdateResult.Fail);

  //Unpacking
  if not Unpacking then
    if SyncErrorMessage(FConsts.Consts.CorruptedFilesError) then
      Exit(TUpdateResult.TryAgain)
    else
      Exit(TUpdateResult.Fail);

  // Deleta arquivo de atualização (.zip)
  if not FIsExe then
    DeleteFiles;

  Done;
  Exit(TUpdateResult.Success);
end;

procedure TUpdater.Update;
var
  FResult: TUpdateResult;
begin
  FIsAbort := False;
  SyncShowView;
  try
    repeat
      FResult := DoUpdate;
    until FResult <> TUpdateResult.TryAgain;
  finally
    SyncCloseView;
  end;
end;

function TUpdater.GetUpdateFileName: string;
const
  ArchiveName   = 'Update';
  CUpdatesFolder = 'Updates';
var
  LExt, LName, LDir: string;
begin
  if FUpdateFile <> '' then
    Exit(FUpdateFile);

  // Item 9.7: o nome vem sanitizado de FUpdateFileName (asset do release ou URL sem query).
  // Nunca aceita diretorio nem URL crua: ExtractFileNameFromUrl devolve '' nesses casos.
  LName := ExtractFileNameFromUrl(FUpdateFileName);

  // Item 10: preserva a extensao (.exe ou .zip) para permitir a deteccao posterior
  if SameText(ExtractFileExt(LName), '.exe') then
    LExt := '.exe'
  else
  begin
    LExt := '.zip';
    if not SameText(ExtractFileExt(LName), LExt) then
      LName := ArchiveName + LExt;
  end;

  LDir   := ExtractFileDir(ParamStr(0)) + PathDelim;
  Result := LDir + LName;

  // O proprio executavel em execucao esta bloqueado para escrita:
  // nesse caso o download vai para a subpasta Updates.
  if SameText(Result, ExpandFileName(ParamStr(0))) then
    Result := LDir + CUpdatesFolder + PathDelim + LName;
end;

procedure TUpdater.UpdateFromFile(FileName: string);
var
  TryAgain: Boolean;
begin
  FUpdateFile := FileName;
  try
    SyncShowView;
    try
      repeat
        // Unpacking
        if Unpacking then
        begin
          TryAgain := False;
          Done;
        end else
          TryAgain := SyncErrorMessage(FConsts.Consts.CorruptedFilesError);
      until not TryAgain;
    finally
      SyncCloseView;
    end;
  finally
    FUpdateFile := '';
  end;
end;

end.