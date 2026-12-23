program HDUpdateTests;

{$APPTYPE CONSOLE}

// Testes sem rede externa (o proxy aponta para uma porta local fechada).
// ExitCode = quantidade de falhas.

uses
  System.SysUtils,
  System.Classes,
  System.IOUtils,
  System.Hash,
  System.JSON,
  System.Zip,
  System.Net.URLClient,
  HDUpdate.Core.Commons,
  HDUpdate.Core.Types,
  HDUpdate.Core.Interfaces,
  HDUpdate.Core.Signature,
  HDUpdate.Core.History,
  HDUpdate.Core.Check,
  HDUpdate.Core.Updater,
  HDUpdate.Internet,
  HDUpdate.Language.Consts.Factory,
  HDUpdate.Internet.Interfaces;

type
  TFakeView = class(TInterfacedObject, IUpdateView)
  public
    Retries   : Integer;  // quantas vezes responde "sim" ao tentar novamente
    OnRetry   : TProc;
    LastError : string;
    procedure SetVersion(const Value: string);
    procedure SetTitulo(const Value: string = '');
    procedure SetStatus(const Value: string);
    procedure SetPngResource(const Value: string);
    procedure SetModel(Model: IUpdateModel);
    procedure SetUpdateState(Value: TUpdateState);
    procedure SetUpdateLog(aLog: string);
    procedure ShowMessage(Message: string);
    function  ShowErrorMessage(Message: string): Boolean;
    procedure ShowMessageError(Message: string);
    procedure Progress(Progress, Length: Integer);
    procedure Close;
    procedure Show;
    procedure SetCancelText(const Value: string);
    procedure SetWaitingText(const Value: string);
  end;

  TTestUpdater = class(TUpdater)
  protected
    procedure Done; override;
  public
    DoneCount: Integer;
    function TryDownload: Boolean;
    function TryUnpack(const AVersion: string): Boolean;
  end;

  // Done real, sem abrir processo: registra a ordem entre mensagem e lancamento
  TLaunchUpdater = class(TUpdater)
  protected
    function LaunchApp(const AFileName: string): Boolean; override;
  public
    LaunchOk: Boolean;
  end;

  // API do GitHub simulada: a lista vem de GReleases e o download copia GZip
  TFakeNet = class(TModelInternet, IModelInternet)
  public
    function GetLatestRelease(out ARelease: TGitHubRelease): Boolean;
    function GetReleases(out AReleases: TGitHubReleases): Boolean;
    function GetVersionUpdate(out AVersion: TFileVersion): boolean;
    function GetURLUpdateINI: string;
    function UpdateLog: string;
    function DowloadFile(aDownURL, APath: string; ADownloadProgress: TReceiveDataEventRef): Boolean;
  end;

  TNetCheck = class(TModelCheck)
  public
    constructor Create;
  end;

  TNetUpdater = class(TLaunchUpdater)
  public
    constructor Create(View: IUpdateView; UpdateInfo: TUpdateInfo); override;
  end;

var
  GFailures: Integer = 0;
  GEvents: string;
  GMessage: string;
  GKeys: TStringArray; // chaves publicas usadas pelo Run
  GRoot, GZip: string;
  GReleases: string; // resposta de /releases; '' = sem conexao

{ TFakeView }

procedure TFakeView.SetVersion(const Value: string); begin end;
procedure TFakeView.SetTitulo(const Value: string); begin end;
procedure TFakeView.SetStatus(const Value: string); begin end;
procedure TFakeView.SetPngResource(const Value: string); begin end;
procedure TFakeView.SetModel(Model: IUpdateModel); begin end;
procedure TFakeView.SetUpdateState(Value: TUpdateState); begin end;
procedure TFakeView.SetUpdateLog(aLog: string); begin end;
procedure TFakeView.ShowMessage(Message: string); begin GEvents := GEvents + 'msg;'; GMessage := Message; end;
procedure TFakeView.Progress(Progress, Length: Integer); begin end;
procedure TFakeView.Close; begin end;
procedure TFakeView.Show; begin end;
procedure TFakeView.SetCancelText(const Value: string); begin end;
procedure TFakeView.SetWaitingText(const Value: string); begin end;

procedure TFakeView.ShowMessageError(Message: string);
begin
  LastError := Message;
  GEvents := GEvents + 'erro;';
end;

function TFakeView.ShowErrorMessage(Message: string): Boolean;
begin
  GEvents := GEvents + 'pergunta;';
  Result := Retries > 0;
  Dec(Retries);
  if Result and Assigned(OnRetry) then
    OnRetry();
end;

{ TTestUpdater }

procedure TTestUpdater.Done;
begin
  Inc(DoneCount);
  if DoneCount > 3 then
    raise Exception.Create('Done em loop');
end;

function TTestUpdater.TryDownload: Boolean;
begin
  Result := Download;
end;

function TTestUpdater.TryUnpack(const AVersion: string): Boolean;
begin
  FExpectedVersion := TFileVersion.Create(AVersion);
  Result := Unpacking;
end;

{ TLaunchUpdater }

function TLaunchUpdater.LaunchApp(const AFileName: string): Boolean;
begin
  GEvents := GEvents + 'abre;';
  Result := LaunchOk;
end;

{ TFakeNet }

function TFakeNet.GetReleases(out AReleases: TGitHubReleases): Boolean;
begin
  Result := ParseReleases(GReleases, AReleases);
end;

function TFakeNet.GetLatestRelease(out ARelease: TGitHubRelease): Boolean;
var
  LAll: TGitHubReleases;
begin
  Result := GetReleases(LAll);
  if Result then
    ARelease := SelectReleases(LAll, '', TAssetType.atAuto)[0];
end;

function TFakeNet.GetVersionUpdate(out AVersion: TFileVersion): boolean;
begin
  AVersion := TFileVersion.Create('1.1.20');
  Result := True;
end;

function TFakeNet.UpdateLog: string;
begin
  Result := 'Log do ini';
end;

function TFakeNet.GetURLUpdateINI: string;
begin
  Result := 'https://exemplo/App.zip';
end;

function TFakeNet.DowloadFile(aDownURL, APath: string; ADownloadProgress: TReceiveDataEventRef): Boolean;
begin
  GEvents := GEvents + 'baixa;';
  TFile.Copy(GZip, APath, True);
  Result := True;
end;

constructor TNetCheck.Create;
begin
  inherited Create;
  FModelInternet := TFakeNet.Create;
end;

constructor TNetUpdater.Create(View: IUpdateView; UpdateInfo: TUpdateInfo);
begin
  inherited;
  FInternet := TFakeNet.Create;
  LaunchOk := True;
end;

{ Apoio }

procedure Check(ACondition: Boolean; const AName: string);
begin
  if ACondition then
    Writeln('  ok     ', AName)
  else
  begin
    Writeln('  FALHOU ', AName);
    Inc(GFailures);
  end;
end;

procedure Put(const AName, AText: string);
begin
  ForceDirectories(ExtractFileDir(GRoot + AName));
  TFile.WriteAllText(GRoot + AName, AText, TEncoding.ASCII);
end;

function Get(const AName: string): string;
begin
  if FileExists(GRoot + AName) then
    Result := TFile.ReadAllText(GRoot + AName, TEncoding.ASCII)
  else
    Result := '<ausente>';
end;

procedure Reset;
begin
  if TDirectory.Exists(GRoot) then
    TDirectory.Delete(GRoot, True);
  ForceDirectories(GRoot);
end;

// AFiles: pares nome, conteudo
procedure MakeZip(const AFiles: array of string; const AManifest: string = ''; const ASignature: string = '');
var
  LZip: TZipFile;
  I: Integer;
begin
  LZip := TZipFile.Create;
  try
    LZip.Open(GZip, zmWrite);
    I := 0;
    while I < High(AFiles) do
    begin
      LZip.Add(TEncoding.ASCII.GetBytes(AFiles[I + 1]), AFiles[I]);
      Inc(I, 2);
    end;
    if AManifest <> '' then
      LZip.Add(TEncoding.UTF8.GetBytes(AManifest), 'manifest.json');
    if ASignature <> '' then
      LZip.Add(TEncoding.ASCII.GetBytes(ASignature), 'manifest.sig');
  finally
    LZip.Free;
  end;
end;

// APairs: pares nome, conteudo cujo hash entra no manifest
function Manifest(const APairs: array of string): string;
var
  I: Integer;
begin
  Result := '';
  I := 0;
  while I < High(APairs) do
  begin
    if Result <> '' then Result := Result + ',';
    Result := Result + Format('"%s":"sha256:%s"', [APairs[I], THashSHA2.GetHashString(APairs[I + 1])]);
    Inc(I, 2);
  end;
  Result := '{"files":{' + Result + '}}';
end;

// Roda UpdateFromFile e devolve quantas vezes o Done foi chamado
function Run(const ANames: TStringArray; AVerify: Boolean; AView: TFakeView): Integer;
var
  LInfo: TUpdateInfo;
  LUpdater: TTestUpdater;
  LView: IUpdateView;
begin
  LView := AView;
  LInfo := Default(TUpdateInfo);
  LInfo.UseReleases := True; // evita a leitura do ini
  LInfo.RootPath := 'sandbox';
  LInfo.ExtractNames := ANames;
  LInfo.VerifyExtractedFiles := AVerify;
  LInfo.PublicKeys := GKeys;
  LInfo.AppId := 'App1';
  LInfo.ActualVersion := TFileVersion.Create('1.1.0');
  LUpdater := TTestUpdater.Create(LView, LInfo);
  try
    try
      LUpdater.UpdateFromFile(GZip);
    except
      on E: Exception do Writeln('  (excecao: ', E.ClassName, ': ', E.Message, ')');
    end;
    Result := LUpdater.DoneCount;
  finally
    LUpdater.Free;
  end;
end;

{ Testes }

procedure TestExtraction;
begin
  Writeln('Extracao');
  Reset;
  MakeZip(['b.dll', 'novo', 'dlls/c.dll', 'novo']);
  Check(Run(['b.dll', 'a.dll', '&ALL'], False, TFakeView.Create) = 1, '&ALL no fim da lista: conclui');
  Check(Get('dlls\c.dll') = 'novo', '&ALL no fim da lista: extrai tudo');

  Reset;
  Put('dlls\c.dll', 'antigo');
  Check(Run(['c.dll'], False, TFakeView.Create) = 1, 'seletiva em subpasta: conclui');
  Check(Get('dlls\c.dll') = 'novo', 'seletiva em subpasta: grava no lugar certo');
  Check(Get('b.dll') = '<ausente>', 'seletiva: nao extrai o que nao foi pedido');
end;

procedure TestRollback;
var
  LView: TFakeView;
begin
  Writeln('Rollback');
  Reset;
  Put('a.dll', 'antigo');
  MakeZip(['a.dll', 'corrompido', 'n.dll', 'x'], Manifest(['a.dll', 'certo', 'n.dll', 'x']));
  LView := TFakeView.Create;
  LView.Retries := 1;
  Check(Run(['&ALL'], True, LView) = 0, 'hash errado: nao conclui');
  Check(Get('a.dll') = 'antigo', 'hash errado + nova tentativa: original restaurado');
  Check(Get('n.dll') = '<ausente>', 'hash errado: arquivo novo removido');
  Check(Get('a.dll.old') = '<ausente>', 'hash errado: nao sobra .old');

  Reset;
  Put('a.dll', 'antigo');
  Check(Run(['a.dll'], True, TFakeView.Create) = 0, 'seletiva com hash errado: nao conclui');
  Check(Get('a.dll') = 'antigo', 'seletiva com hash errado: original restaurado');
end;

procedure TestManifest;
begin
  Writeln('Manifest');
  Reset;
  Put('a.dll', 'antigo');
  MakeZip(['a.dll', 'novo']);
  Check(Run(['&ALL'], True, TFakeView.Create) = 0, 'sem manifest: recusa');
  Check(Get('a.dll') = 'antigo', 'sem manifest: original intacto');

  MakeZip(['a.dll', 'novo', 'extra.dll', 'x'], Manifest(['a.dll', 'novo']));
  Check(Run(['&ALL'], True, TFakeView.Create) = 0, 'arquivo fora do manifest: recusa');

  MakeZip(['a.dll', 'novo'], Manifest(['a.dll', 'novo', 'falta.dll', 'x']));
  Check(Run(['&ALL'], True, TFakeView.Create) = 0, 'arquivo listado e ausente do zip: recusa');

  Reset;
  Put('a.dll', 'antigo');
  MakeZip(['a.dll', 'novo', 'sub/b.dll', 'y'], Manifest(['a.dll', 'novo', 'sub/b.dll', 'y']));
  Check(Run(['&ALL'], True, TFakeView.Create) = 1, 'manifest correto: conclui');
  Check((Get('a.dll') = 'novo') and (Get('sub\b.dll') = 'y'), 'manifest correto: arquivos novos');
end;

procedure TestLockedFile;
var
  LLock: TFileStream;
begin
  Writeln('Arquivo em uso');
  Reset;
  Put('a.dll', 'antigo');
  Put('b.dll', 'antigo');
  MakeZip(['a.dll', 'novo', 'b.dll', 'novo']);
  LLock := TFileStream.Create(GRoot + 'b.dll', fmOpenRead or fmShareExclusive);
  try
    Check(Run(['&ALL'], False, TFakeView.Create) = 0, 'arquivo travado: nao conclui');
  finally
    LLock.Free;
  end;
  Check((Get('a.dll') = 'antigo') and (Get('b.dll') = 'antigo'), 'arquivo travado: originais restaurados');

  MakeZip(['../fora.dll', 'x']);
  Check(Run(['&ALL'], False, TFakeView.Create) = 0, 'caminho com ..: recusa');
  Check(not FileExists(GRoot + '..\fora.dll'), 'caminho com ..: nada gravado fora da pasta');
end;

function Signed(const AApp, AVersion: string): string;
begin
  Result := Manifest(['a.dll', 'novo']).Replace('{"files"',
    Format('{"app":"%s","appVersion":"%s","files"', [AApp, AVersion]));
end;

procedure TestSignature;
var
  LPriv, LPub, LPriv2, LPub2, LText: string;

  procedure Refused(const AName: string);
  begin
    Check((Run(['&ALL'], False, TFakeView.Create) = 0) and (Get('a.dll') = 'antigo'), AName + ': recusa');
  end;

  function Unpack(const AVersion: string): Boolean;
  var
    LInfo: TUpdateInfo;
    LUpdater: TTestUpdater;
    LView: IUpdateView;
  begin
    LView := TFakeView.Create;
    LInfo := Default(TUpdateInfo);
    LInfo.UseReleases := True;
    LInfo.RootPath := 'sandbox';
    LInfo.ExtractNames := ['&ALL'];
    LInfo.PublicKeys := [LPub];
    TFile.Copy(GZip, ExtractFilePath(ParamStr(0)) + 'Update.zip', True);
    LUpdater := TTestUpdater.Create(LView, LInfo);
    try
      Result := LUpdater.TryUnpack(AVersion);
    finally
      LUpdater.Free;
      System.SysUtils.DeleteFile(ExtractFilePath(ParamStr(0)) + 'Update.zip');
    end;
  end;

begin
  Writeln('Assinatura');
  THDSignature.NewKeyPair(LPriv, LPub);
  THDSignature.NewKeyPair(LPriv2, LPub2);
  Reset;
  Put('a.dll', 'antigo');
  GKeys := [LPub];
  try
    LText := Signed('App1', '1.2.0');

    MakeZip(['a.dll', 'novo'], LText);
    Refused('sem assinatura');
    MakeZip(['a.dll', 'novo'], LText, 'lixo');
    Refused('assinatura malformada');
    MakeZip(['a.dll', 'novo'], LText, THDSignature.Sign(TEncoding.UTF8.GetBytes(LText), LPriv2));
    Refused('assinado com outra chave');
    MakeZip(['a.dll', 'novo'], LText + ' ', THDSignature.Sign(TEncoding.UTF8.GetBytes(LText), LPriv));
    Refused('manifest alterado');
    MakeZip(['a.dll', 'trocado'], LText, THDSignature.Sign(TEncoding.UTF8.GetBytes(LText), LPriv));
    Refused('arquivo trocado');
    MakeZip(['a.dll', 'novo', 'extra.dll', 'x'], LText, THDSignature.Sign(TEncoding.UTF8.GetBytes(LText), LPriv));
    Refused('arquivo acrescentado');

    LText := Signed('App2', '1.2.0');
    MakeZip(['a.dll', 'novo'], LText, THDSignature.Sign(TEncoding.UTF8.GetBytes(LText), LPriv));
    Refused('pacote de outro app');
    LText := Signed('App1', '1.0.0');
    MakeZip(['a.dll', 'novo'], LText, THDSignature.Sign(TEncoding.UTF8.GetBytes(LText), LPriv));
    Refused('versao menor que a atual');
    LText := Manifest(['a.dll', 'novo']);
    MakeZip(['a.dll', 'novo'], LText, THDSignature.Sign(TEncoding.UTF8.GetBytes(LText), LPriv));
    Refused('assinado sem app e versao');

    LText := Signed('App1', '1.2.0');
    MakeZip(['a.dll', 'novo'], LText, THDSignature.Sign(TEncoding.UTF8.GetBytes(LText), LPriv));
    GKeys := [''];
    Refused('chave publica vazia');
    Check(not Unpack('1.3.0'), 'pacote antigo anunciado como novo: recusa');
    Check(Get('a.dll') = 'antigo', 'pacote antigo anunciado como novo: original intacto');
    Check(Unpack('1.2.0'), 'versao igual a anunciada: aceita');

    Put('a.dll', 'antigo');
    GKeys := [LPub2, LPub];
    Check((Run(['&ALL'], False, TFakeView.Create) = 1) and (Get('a.dll') = 'novo'), 'valido com a segunda chave: aceita');

    TFile.WriteAllText(GZip, 'MZ instalador solto');
    Check(Run(['&ALL'], False, TFakeView.Create) = 0, '.exe solto com PublicKeys: recusa');
  finally
    GKeys := nil;
  end;
end;

procedure TestRetryLoop;
var
  LView: TFakeView;
begin
  Writeln('UpdateFromFile');
  Reset;
  TFile.WriteAllText(GZip, 'isto nao e um zip');
  LView := TFakeView.Create;
  LView.Retries := 1;
  LView.OnRetry := procedure begin MakeZip(['a.dll', 'novo']); end;
  Check(Run(['&ALL'], False, LView) = 1, 'falha e depois sucesso: Done uma unica vez');
end;

procedure TestDone(const AName, AExe: string; ALaunchOk: Boolean; const AExpected, AMessage: string);
var
  LInfo: TUpdateInfo;
  LUpdater: TLaunchUpdater;
  LView: IUpdateView;
begin
  LView := TFakeView.Create;
  LInfo := Default(TUpdateInfo);
  LInfo.UseReleases := True;
  LInfo.RootPath := 'sandbox';
  LInfo.ExtractNames := ['&ALL'];
  LInfo.ExeUpdateApp := AExe;
  GEvents := '';
  GMessage := '';
  LUpdater := TLaunchUpdater.Create(LView, LInfo);
  try
    LUpdater.LaunchOk := ALaunchOk;
    LUpdater.UpdateFromFile(AName);
    Check(GEvents = AExpected, ExtractFileExt(AName) + ': ordem ' + GEvents);
    Check(GMessage = AMessage, ExtractFileExt(AName) + ' abrindo ' + ExtractFileName(AExe) + ': mensagem certa');
    Check(LUpdater.RestartApp = ALaunchOk, ExtractFileExt(AName) + ': so encerra o app se abriu o novo');
  finally
    LUpdater.Free;
  end;
end;

procedure TestLaunchOrder;
var
  LSelf, LRestart, LInstaller: string;
begin
  LSelf := ExtractFileName(ParamStr(0));
  LRestart := TFactoryConsts.Global.Consts.DoneMessageRestart;
  LInstaller := TFactoryConsts.Global.Consts.InstallerReady;
  Writeln('Conclusao');
  Reset;
  MakeZip(['a.dll', 'novo']);
  TestDone(GZip, LSelf, True, 'msg;abre;', LRestart);
  TestDone(GZip, 'Setup.exe', True, 'msg;abre;', LInstaller);
  TestDone(ParamStr(0), LSelf, True, 'msg;abre;', LInstaller);
  TestDone(GZip, LSelf, False, 'msg;abre;erro;', LRestart);
end;

function Rel(const ATag: string; const AExtra: string = ''; const AAsset: string = 'App.zip'): string;
begin
  Result := Format('{"tag_name":"%s","name":null,"body":"Notas \u00e7 %s","published_at":"2026-12-10T15:00:00Z",' +
    '"assets":[{"id":7,"name":"%s"}]%s}', [ATag, ATag, AAsset, AExtra]);
end;

function NewCheck(const AActual: string; AReleases: Boolean = True): IModelCheck;
begin
  Result := TNetCheck.Create;
  Result.UseReleases(AReleases).AppId('App/1').ReleaseAssetName('App.zip')
    .ActualVersion(TFileVersion.Create(AActual));
end;

// Resumo da lista: versao, * = instalada, < = pode voltar
function Summary(const AJson: string): string;
var
  LJson, LItem: TJSONValue;
begin
  Result := '';
  LJson := TJSONObject.ParseJSONValue(AJson);
  try
    for LItem in LJson as TJSONArray do
    begin
      Result := Result + LItem.GetValue<string>('version');
      if LItem.GetValue<Boolean>('installed') then Result := Result + '*';
      if LItem.GetValue<Boolean>('canRevert') then Result := Result + '<';
      Result := Result + ' ';
    end;
  finally
    LJson.Free;
  end;
  Result := Result.Trim;
end;

procedure ClearHistory;
begin
  if TDirectory.Exists(HistorySharedRoot) then TDirectory.Delete(HistorySharedRoot, True);
  if TDirectory.Exists(HistoryUserRoot) then TDirectory.Delete(HistoryUserRoot, True);
end;

// ARevert = '' faz a atualizacao normal. Devolve o ultimo erro mostrado
function RunNet(const AActual, ARevert: string; AReleases: Boolean = True): string;
var
  LInfo: TUpdateInfo;
  LUpdater: TNetUpdater;
  LView: TFakeView;
  LRef: IUpdateView;
begin
  Put('a.dll', 'antigo');
  if Length(GKeys) = 0 then MakeZip(['a.dll', 'novo']);
  GEvents := '';
  LView := TFakeView.Create;
  LRef := LView;
  LInfo := NewCheck(AActual, AReleases).UpdateInfo;
  LInfo.RootPath := 'sandbox';
  LInfo.ExtractNames := ['&ALL'];
  LInfo.RevertVersion := ARevert;
  LInfo.PublicKeys := GKeys;
  LUpdater := TNetUpdater.Create(LRef, LInfo);
  try
    LUpdater.Update;
    Result := LView.LastError;
  finally
    LUpdater.Free;
  end;
end;

procedure TestReleaseList;
var
  LCheck: IModelCheck;
  LJson: string;
  LValue: TJSONValue;
begin
  Writeln('Lista de versoes');
  Reset;
  ClearHistory;
  GReleases := '[' + Rel('1.1.9') + ',' + Rel('v1.1.20') + ',' + Rel('1.1.19') + ',' +
    Rel('1.2.0', ',"draft":true') + ',' + Rel('1.3.0', ',"prerelease":true') + ',' +
    Rel('1.1.18', '', 'Outro.zip') + ',' + Rel('nightly') + ',{"tag_name":"1.1.17","assets":[]}]';
  LCheck := NewCheck('1.1.19');
  LJson := LCheck.GetReleasesJSON(10);
  Check(Summary(LJson) = '1.1.20 1.1.19* 1.1.9<', 'filtra, ordena e marca: ' + Summary(LJson));
  Check(Summary(LCheck.GetReleasesJSON(2)) = '1.1.20 1.1.19*', 'respeita a quantidade');
  LValue := TJSONObject.ParseJSONValue(LJson);
  try
    Check(LValue.GetValue<string>('[0].tag') = 'v1.1.20', 'tag original');
    Check(LValue.GetValue<string>('[0].name') = '', 'nome nulo vira vazio');
    Check(LValue.GetValue<string>('[0].date') = '2026-12-10', 'data');
    Check(LValue.GetValue<string>('[0].notes') = 'Notas '#$E7' v1.1.20', 'notas com acento');
  finally
    LValue.Free;
  end;
  Check(not LCheck.CheckFailed, 'lista lida: sem falha');
  GReleases := '[]';
  Check((LCheck.GetReleasesJSON(10) = '[]') and not LCheck.CheckFailed, 'sem releases: [] sem falha');
  GReleases := '{"message":"Bad credentials"}';
  Check((LCheck.GetReleasesJSON(10) = '[]') and LCheck.CheckFailed, 'erro da API: [] com falha');
  GReleases := '';
  Check((LCheck.GetReleasesJSON(10) = '[]') and LCheck.CheckFailed, 'sem conexao: [] com falha');
  LCheck := NewCheck('1.0', False);
  Check((LCheck.GetReleasesJSON(10) = '[]') and not LCheck.CheckFailed, 'modo classico: []');
end;

procedure TestRevert;
var
  LVersion: string;
  LPriv, LPub, LText: string;
  LInvalid: string;
begin
  Writeln('Volta de versao');
  Reset;
  ClearHistory;
  LInvalid := TFactoryConsts.Global.Consts.RevertInvalid;
  GReleases := '[' + Rel('1.1.20') + ',' + Rel('1.1.19') + ',' + Rel('1.1.18', '', 'Outro.zip') + ']';

  for LVersion in TArray<string>.Create('1.1.20', '1.1.21', '1.1.18', '1.1.7', 'abc', '1.1.x') do
  begin
    Check(RunNet('1.1.20', LVersion) = LInvalid + LVersion, 'recusa ' + LVersion);
    Check((GEvents = 'erro;') and (Get('a.dll') = 'antigo'), 'recusa ' + LVersion + ': nada alterado');
  end;
  Check(NewCheck('1.1.19').CheckUpdate, 'recusa nao ignora o aviso');

  Check(RunNet('1.1.20', '1.1.19') = '', 'volta para 1.1.19');
  Check((GEvents = 'baixa;msg;abre;') and (Get('a.dll') = 'novo'), 'volta: instala e abre: ' + GEvents);
  Check(not NewCheck('1.1.19').CheckUpdate, 'aviso da 1.1.20 ignorado');
  Check(NewCheck('1.1.19').AppId('App2').CheckUpdate, 'outro app nao e afetado');
  Check(NewCheck('1.1.19').GetVersionUpdate.ToString = '1.1.20.0', 'GetVersionUpdate continua informando a ultima');
  Check(NewCheck('1.1.19').GetWhatsNewJSON = '', 'volta nao mostra novidades');
  GReleases := '[' + Rel('1.1.21') + ',' + Rel('1.1.20') + ',' + Rel('1.1.19') + ']';
  Check(NewCheck('1.1.19').CheckUpdate, 'versao maior reativa o aviso');

  // Assinado: precisa ser exatamente a versao escolhida
  ClearHistory;
  THDSignature.NewKeyPair(LPriv, LPub);
  GKeys := [LPub];
  try
    LText := Signed('App/1', '1.1.19');
    MakeZip(['a.dll', 'novo'], LText, THDSignature.Sign(TEncoding.UTF8.GetBytes(LText), LPriv));
    Check((RunNet('1.1.20', '1.1.19') = '') and (Get('a.dll') = 'novo'), 'assinado com a versao escolhida: aceita');
    ClearHistory;
    LText := Signed('App/1', '1.1.18');
    MakeZip(['a.dll', 'novo'], LText, THDSignature.Sign(TEncoding.UTF8.GetBytes(LText), LPriv));
    Check((RunNet('1.1.20', '1.1.19') <> '') and (Get('a.dll') = 'antigo'), 'assinado com outra versao: recusa');
    Check(GEvents = 'baixa;erro;', 'assinado com outra versao: so o motivo, sem tentar de novo: ' + GEvents);
    MakeZip(['a.dll', 'novo']);
    Check((RunNet('1.1.20', '1.1.19') <> '') and (Get('a.dll') = 'antigo'), 'sem assinatura: recusa');
    Check(GEvents = 'baixa;erro;', 'sem assinatura: so o motivo, sem tentar de novo: ' + GEvents);
    MakeZip(['a.dll', 'novo'], LText, 'lixo');
    RunNet('1.1.20', '1.1.19');
    Check(GEvents = 'baixa;erro;', 'assinatura invalida: so o motivo, sem tentar de novo: ' + GEvents);
    GEvents := '';
    Run(['&ALL'], False, TFakeView.Create);
    Check(GEvents = 'erro;', 'UpdateFromFile recusado: so o motivo: ' + GEvents);
    TFile.WriteAllText(GZip, 'isto nao e um zip');
    RunNet('1.1.20', '1.1.19');
    Check(GEvents = 'baixa;pergunta;', 'download corrompido: oferece nova tentativa: ' + GEvents);
    Check(NewCheck('1.1.19').CheckUpdate, 'volta que falhou nao ignora o aviso');
  finally
    GKeys := nil;
  end;
end;

procedure TestWhatsNew;
var
  LJson: string;
  LRoot: string;
begin
  Writeln('Novidades');
  Reset;
  ClearHistory;
  GReleases := '[' + Rel('1.1.20') + ',' + Rel('1.1.19') + ']';
  Check(NewCheck('1.1.20').GetWhatsNewJSON = '', 'primeira instalacao: nada');
  RunNet('1.1.19', '');
  Check(Get('a.dll') = 'novo', 'atualizacao normal continua funcionando');
  Check(NewCheck('1.1.19').GetWhatsNewJSON = '', 'instalador cancelado: nada');
  LJson := NewCheck('1.1.20').GetWhatsNewJSON;
  Check(LJson.Contains('"version":"1.1.20"') and LJson.Contains('Notas'), 'versao nova: mostra');
  Check(NewCheck('1.1.20').GetWhatsNewJSON = '', 'segunda abertura: nada');
  TDirectory.Delete(HistoryUserRoot, True);
  Check(NewCheck('1.1.20').GetWhatsNewJSON <> '', 'outro usuario do Windows: mostra');

  ClearHistory;
  RunNet('1.1.19', '', False);
  Check(Get('a.dll') = 'novo', 'modo classico: atualiza');
  LJson := NewCheck('1.1.20', False).GetWhatsNewJSON;
  Check(LJson.Contains('"version":"1.1.20.0"') and LJson.Contains('Log do ini'), 'modo classico: mostra o Log');

  // Pasta impossivel de criar: ha um arquivo no lugar dela
  ClearHistory;
  LRoot := HistorySharedRoot;
  HistorySharedRoot := GZip;
  try
    RunNet('1.1.20', '1.1.19');
    Check(GEvents = 'baixa;msg;abre;', 'falha ao gravar nao interrompe: ' + GEvents);
  finally
    HistorySharedRoot := LRoot;
  end;
end;

procedure TestVersion;
begin
  Writeln('Versao');
  Check(TFileVersion.Create('1.0.0.11-beta').ToString = '1.0.0.11', 'sufixo -beta');
  Check(TFileVersion.Create('1.2.3+meta.9').ToString = '1.2.3.0', 'sufixo +meta');
  Check(TFileVersion.Create('1.2.3.4').ToString = '1.2.3.4', 'versao simples');
  Check(TFileVersion.Create('').ToString = '0.0.0.0', 'versao vazia');
end;

procedure TestOffline(AUseReleases: Boolean; const AMode: string);
var
  LCheck: IModelCheck;
  LCalled, LAvailable: Boolean;
  LLimit: UInt64;
begin
  LCheck := TModelCheck.New.GitUserName('u').GitRepo('r').GitIni('updates.ini').UseReleases(AUseReleases);
  LCalled := False;
  LAvailable := True;
  LCheck.UpdateCheckProc(TFileVersion.Create('1.0'),
    procedure(AOk: Boolean; AVersion: TFileVersion)
    begin
      LCalled := True;
      LAvailable := AOk;
    end);
  LLimit := TThread.GetTickCount64 + 30000;
  while (not LCalled) and (TThread.GetTickCount64 < LLimit) do
    CheckSynchronize(50);
  Check(LCalled and not LAvailable, AMode + ' offline: callback chamado com False');
{$IFNDEF BASELINE}
  Check(LCheck.CheckFailed, AMode + ' offline: sinaliza falha');
{$ENDIF}
end;

procedure TestNetwork;
var
  LNet: IModelInternet;
  LRelease: TGitHubRelease;
  LOk: Boolean;
  LInfo: TUpdateInfo;
  LView: TFakeView;
  LRef: IUpdateView;
  LUpdater: TTestUpdater;
begin
  Writeln('Rede');
  LNet := TModelInternet.New;
  LOk := True;
  try
    LOk := LNet.GetLatestRelease(LRelease);
    Check(not LOk, 'GetLatestRelease offline: False sem excecao');
  except
    on E: Exception do Check(False, 'GetLatestRelease offline vazou ' + E.ClassName);
  end;
  TestOffline(True, 'Releases');
  TestOffline(False, 'Classico');

  LInfo := Default(TUpdateInfo);
  LInfo.UseReleases := True;
  LInfo.RequireAssetHash := True;
  LView := TFakeView.Create;
  LRef := LView;
  LUpdater := TTestUpdater.Create(LRef, LInfo);
  try
    Check(not LUpdater.TryDownload, 'RequireAssetHash sem digest: recusa');
    Check(LView.LastError <> '', 'RequireAssetHash sem digest: explica o motivo');
  finally
    LUpdater.Free;
  end;
end;

begin
  GRoot := ExtractFilePath(ParamStr(0)) + 'sandbox\';
  GZip  := ExtractFilePath(ParamStr(0)) + 'pacote.zip';
  HistorySharedRoot := ExtractFilePath(ParamStr(0)) + 'historico-pc';
  HistoryUserRoot   := ExtractFilePath(ParamStr(0)) + 'historico-usuario';
  // Porta local fechada: nenhum teste sai para a internet
  ProxySettings := TProxySettings.Create('127.0.0.1', 1);
  try
    TestExtraction;
    TestRollback;
    TestManifest;
    TestLockedFile;
    TestSignature;
    TestRetryLoop;
    TestLaunchOrder;
    TestReleaseList;
    TestRevert;
    TestWhatsNew;
    TestVersion;
    TestNetwork;
  except
    on E: Exception do
    begin
      Writeln('ERRO ', E.ClassName, ': ', E.Message);
      Inc(GFailures);
    end;
  end;
  if TDirectory.Exists(GRoot) then TDirectory.Delete(GRoot, True);
  if FileExists(GZip) then TFile.Delete(GZip);
  ClearHistory;
  Writeln;
  Writeln('Falhas: ', GFailures);
  ExitCode := GFailures;
end.
