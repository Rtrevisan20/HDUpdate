unit Samples.Main;

interface

uses
  HDMessageDlg,
  HDMessageDlg.Interfaces,
  FMX.Controls,
  FMX.Controls.Presentation,
  FMX.Dialogs,
  FMX.Forms,
  FMX.Graphics,
  FMX.StdCtrls,
  FMX.Types,
  System.Classes,
  System.SysUtils,
  System.Types,
  System.UITypes,
  System.Variants,
  HDUpdate,
  HDUpdate.Core.Types;

type
  TForm1 = class(TForm)
    btnCheckVersion: TButton;
    lblVersion      : TLabel;
    btnUpdateNow: TButton;
    btnUpdateStandalone: TButton;
    btnUpdateReleases: TButton;
    btnUpdateWithHash: TButton;
    btnUpdateExeAsset: TButton;
    btnUpdateZipAsset: TButton;
    btnLanguagePT: TButton;
    btnLanguageEN: TButton;
    btnUpdateHashConsole: TButton;
    btnUpdateHashSamples: TButton;
    btnGetVersion: TButton;
    procedure btnCheckVersionClick(Sender: TObject);
    procedure btnUpdateNowClick(Sender: TObject);
    procedure btnUpdateStandaloneClick(Sender: TObject);
    procedure btnUpdateReleasesClick(Sender: TObject);
    procedure btnUpdateWithHashClick(Sender: TObject);
    procedure btnUpdateExeAssetClick(Sender: TObject);
    procedure btnUpdateZipAssetClick(Sender: TObject);
    procedure btnLanguagePTClick(Sender: TObject);
    procedure btnLanguageENClick(Sender: TObject);
    procedure btnUpdateHashConsoleClick(Sender: TObject);
    procedure btnUpdateHashSamplesClick(Sender: TObject);
    procedure btnGetVersionClick(Sender: TObject);
  private
    procedure ConfigureCommon;
    procedure ConfigureClassic(const AIniKey, AExeName: string);
    procedure ConfigureReleases(const AAssetName: string);
    procedure ShowVersion;
    procedure ShowResult(const ATitle, AMsg: string);
  public
  end;

var
  Form1: TForm1;

implementation

uses
  EnvConfig,
  HDUpdate.Internet; // HttpConnectionTimeout / HttpResponseTimeout

const
  cVERSAO_ATUAL = '1.0.0';

{$R *.fmx}

// GlobalUpdate é uma instância única: o que um botão configura continua valendo
// para o próximo. Por isso todas as opções voltam ao padrão aqui.
// O idioma fica de fora: quem escolhe são os botões pt-BR / en-US.
procedure TForm1.ConfigureCommon;
begin
  // Timeouts HTTP em ms (opcional)
  HttpConnectionTimeout := 15000;
  HttpResponseTimeout   := 60000; // por leitura, não pelo download inteiro

  GlobalUpdate
    .GitAuth(True)
    .GitToken(GetGitToken)
    .GitUserName('Rtrevisan20')
    .GitRepo('Updates')
    .ActualVersion(cVERSAO_ATUAL)
    .ExtractNames(['&ALL'])
    .ExeUpdateApp('Samples.exe')
    .KillTaskApp(ExtractFileName(ParamStr(0)))
    .Titulo('')
    .UseReleases(False)
    .ReleaseAssetName('')
    .AssetType(TAssetType.atAuto)
    .RequireAssetHash(False)
    .VerifyExtractedFiles(False);
end;

// Modo clássico: branch master + updates.ini
procedure TForm1.ConfigureClassic(const AIniKey, AExeName: string);
begin
  ConfigureCommon;
  GlobalUpdate
    .GitIni('updates.ini')
    .IniKeyName(AIniKey)
    .ExeUpdateApp(AExeName);
end;

// Modo Releases: /releases/latest
procedure TForm1.ConfigureReleases(const AAssetName: string);
begin
  ConfigureCommon;
  GlobalUpdate
    .UseReleases(True)
    // Obrigatório aqui: a release tem mais de um asset com a mesma extensão
    .ReleaseAssetName(AAssetName)
    // Confere o SHA-256 do download. Asset sem digest na API é recusado
    .RequireAssetHash(True);
end;

procedure TForm1.ShowResult(const ATitle, AMsg: string);
begin
  THDMessageDlg.New
    .MsgTitle(ATitle)
    .MsgBody(AMsg)
    .MsgIcon(TiMessage)
    .MsgType(TyOK)
    .DisplayMessage;
end;

procedure TForm1.ShowVersion;
var
  LVersion: TFileVersion;
begin
  LVersion := TFileVersion.Create(GlobalUpdate.GetVersionUpdate);

  // GetVersionUpdate devolve 0.0.0.0 quando não consegue consultar o servidor
  if LVersion = TFileVersion.Create('') then
    ShowResult('Falha na consulta', 'Nao foi possivel obter a versao. Verifique a conexao, o token e o repositorio.')
  else if LVersion > TFileVersion.Create(cVERSAO_ATUAL) then
    ShowResult('Versao Disponivel', 'Nova versao: ' + LVersion.ToString)
  else
    ShowResult('Sem Atualizacao', 'Sistema ja esta na ultima versao: ' + LVersion.ToString);
end;

{ Modo clássico }

procedure TForm1.btnCheckVersionClick(Sender: TObject);
begin
  ConfigureClassic('HDUpdate.Samples', 'Samples.exe');
  ShowVersion;
end;

// UpdateNow já faz tudo: consulta em segundo plano, pergunta se deseja atualizar,
// avisa que está na última versão e, se a consulta falhar, oferece nova tentativa.
// Não é preciso chamar GetUpdate/GetVersionUpdate antes (seriam consultas repetidas).
procedure TForm1.btnUpdateNowClick(Sender: TObject);
begin
  ConfigureClassic('HDUpdate.Samples', 'Samples.exe');
  GlobalUpdate.UpdateNow;
end;

// VerifyExtractedFiles exige um manifest.json no zip (tools\GenerateManifest App.zip).
// Sem manifest, ou com hash divergente, a atualização é recusada e desfeita.
// RequireAssetHash não é usado aqui: o modo clássico não tem digest para comparar.
procedure TForm1.btnUpdateHashConsoleClick(Sender: TObject);
begin
  ConfigureClassic('HDUpdate.Console', 'Console.exe');
  GlobalUpdate
    .VerifyExtractedFiles(True)
    .UpdateNow;
end;

procedure TForm1.btnUpdateHashSamplesClick(Sender: TObject);
begin
  ConfigureClassic('HDUpdate.Samples', 'Samples.exe');
  GlobalUpdate
    .VerifyExtractedFiles(True)
    .UpdateNow;
end;

// Standalone só consulta e abre o ExeUpdateApp, que deve ser um atualizador externo
procedure TForm1.btnUpdateStandaloneClick(Sender: TObject);
begin
  ConfigureClassic('HDUpdate.Samples', 'Samples.exe');
  GlobalUpdate
    .Titulo('Atualizacao Standalone')
    .Standalone;
end;

{ Modo Releases }

procedure TForm1.btnGetVersionClick(Sender: TObject);
begin
  ConfigureReleases('Samples.zip');
  ShowVersion;
end;

procedure TForm1.btnUpdateReleasesClick(Sender: TObject);
begin
  ConfigureReleases('Samples.zip');
  GlobalUpdate.UpdateNow;
end;

// Hash do download (digest da API) + hash de cada arquivo extraído (manifest.json)
procedure TForm1.btnUpdateWithHashClick(Sender: TObject);
begin
  ConfigureReleases('Samples.zip');
  GlobalUpdate
    .VerifyExtractedFiles(True)
    .UpdateNow;
end;

// Asset .exe: é baixado, conferido pelo digest e executado (não há extração)
procedure TForm1.btnUpdateExeAssetClick(Sender: TObject);
begin
  ConfigureReleases('Samples.exe');
  GlobalUpdate
    .AssetType(TAssetType.atExe)
    .UpdateNow;
end;

procedure TForm1.btnUpdateZipAssetClick(Sender: TObject);
begin
  ConfigureReleases('Samples.zip');
  GlobalUpdate
    .AssetType(TAssetType.atZip)
    .VerifyExtractedFiles(True)
    .UpdateNow;
end;

{ Idioma }

procedure TForm1.btnLanguagePTClick(Sender: TObject);
begin
  GlobalUpdate.Language('pt-BR');
  ShowResult('Idioma', 'Idioma alterado para Portugues (pt-BR)');
end;

procedure TForm1.btnLanguageENClick(Sender: TObject);
begin
  GlobalUpdate.Language('en-US');
  ShowResult('Language', 'Language changed to English (en-US)');
end;

end.
