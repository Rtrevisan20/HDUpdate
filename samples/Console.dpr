program Console;

{$APPTYPE CONSOLE}

{$R *.res}

uses
  System.SysUtils,
  EnvConfig,
  HDUpdate in '..\core\src\HDUpdate.pas',
  HDUpdate.Core.Check in '..\core\src\core\HDUpdate.Core.Check.pas',
  HDUpdate.Core.Commons in '..\core\src\core\HDUpdate.Core.Commons.pas',
  HDUpdate.Core.Interfaces in '..\core\src\core\HDUpdate.Core.Interfaces.pas',
  HDUpdate.Core.Types in '..\core\src\core\HDUpdate.Core.Types.pas',
  HDUpdate.Core.Update.Thread in '..\core\src\core\HDUpdate.Core.Update.Thread.pas',
  HDUpdate.Core.Updater in '..\core\src\core\HDUpdate.Core.Updater.pas',
  HDUpdate.Core.History in '..\core\src\core\HDUpdate.Core.History.pas',
  HDUpdate.Core.Signature in '..\core\src\core\HDUpdate.Core.Signature.pas',
  HDUpdate.Core.Utils in '..\core\src\core\HDUpdate.Core.Utils.pas',
  HDUpdate.Internet.Factory in '..\core\src\internet\HDUpdate.Internet.Factory.pas',
  HDUpdate.Internet.HttpClientHook in '..\core\src\internet\HDUpdate.Internet.HttpClientHook.pas',
  HDUpdate.Internet.Interfaces in '..\core\src\internet\HDUpdate.Internet.Interfaces.pas',
  HDUpdate.Internet in '..\core\src\internet\HDUpdate.Internet.pas',
  HDUpdate.Language.Consts.Factory in '..\core\src\language\HDUpdate.Language.Consts.Factory.pas',
  HDUpdate.Language.Interfaces in '..\core\src\language\HDUpdate.Language.Interfaces.pas',
  HDUpdate.Language.PTbr in '..\core\src\language\HDUpdate.Language.PTbr.pas',
  HDUpdate.Language.US in '..\core\src\language\HDUpdate.Language.US.pas',
  HDUpdate.View.Update in '..\core\src\view\HDUpdate.View.Update.pas' {ViewUpdate},
  HDUpdate.View.Update.Thread in '..\core\src\view\HDUpdate.View.Update.Thread.pas',
  HDUpdate.View.Utils in '..\core\src\view\HDUpdate.View.Utils.pas';

const
  cVERSAO_ATUAL = '1.0.0';

// GlobalUpdate é uma instância única: o que um exemplo configura continua valendo
// para o próximo. Por isso todas as opções voltam ao padrão aqui.
procedure ConfigureCommon;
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
    .ExeUpdateApp('Console.exe')
    .UseReleases(False)
    .ReleaseAssetName('')
    .AssetType(TAssetType.atAuto)
    .RequireAssetHash(False)
    .VerifyExtractedFiles(False)
    .Language('pt-BR');
end;

// Modo clássico: branch master + updates.ini
procedure ConfigureClassic;
begin
  ConfigureCommon;
  GlobalUpdate
    .GitIni('updates.ini')
    .IniKeyName('HDUpdate.Console');
end;

// Modo Releases: /releases/latest
procedure ConfigureReleases(const AAssetName: string);
begin
  ConfigureCommon;
  GlobalUpdate
    .UseReleases(True)
    // Obrigatório quando a release tem mais de um asset com a mesma extensão.
    // Com o nome informado, o AssetType não interfere na escolha
    .ReleaseAssetName(AAssetName)
    // Confere o SHA-256 do download. Asset sem digest na API é recusado
    .RequireAssetHash(True);
end;

// Só consulta: este exemplo não baixa nem instala nada
procedure CheckAndReport;
var
  LAvailable: Boolean;
  LVersion: TFileVersion;
begin
  LAvailable := GlobalUpdate.GetUpdate;
  LVersion   := TFileVersion.Create(GlobalUpdate.GetVersionUpdate);

  if LAvailable then
    Writeln('Atualizacao disponivel: ', LVersion.ToString)
  // GetVersionUpdate devolve 0.0.0.0 quando não consegue consultar o servidor
  else if LVersion = TFileVersion.Create('') then
    Writeln('Falha na consulta. Verifique a conexao, o token e o repositorio.')
  else if LVersion > TFileVersion.Create(cVERSAO_ATUAL) then
    Writeln('Versao ', LVersion.ToString, ' publicada, mas sem o asset esperado.')
  else
    Writeln('Sistema ja esta na ultima versao: ', LVersion.ToString);

  Writeln('');
end;

begin
  try
    ReportMemoryLeaksOnShutdown := True;

    Writeln('=== HDUpdate Sample - Console ===');
    Writeln('Consulta de atualizacoes (modo classico e Releases)');
    Writeln('');

    Writeln('--- Exemplo 1: Modo classico (updates.ini) ---');
    ConfigureClassic;
    CheckAndReport;

    Writeln('--- Exemplo 2: Modo classico + hash dos arquivos extraidos ---');
    Writeln('(Ao atualizar, exige manifest.json no zip: GenerateManifest.exe Console.zip)');
    ConfigureClassic;
    GlobalUpdate.VerifyExtractedFiles(True);
    CheckAndReport;

    Writeln('--- Exemplo 3: Modo Releases + hash do download ---');
    ConfigureReleases('Console.zip');
    CheckAndReport;

    Writeln('--- Exemplo 4: Modo Releases + hash do download e dos arquivos extraidos ---');
    ConfigureReleases('Console.zip');
    GlobalUpdate.VerifyExtractedFiles(True);
    CheckAndReport;

    Writeln('--- Exemplo 5: Modo Releases com asset .exe ---');
    Writeln('(Ao atualizar, o .exe e conferido pelo digest e executado, sem extracao)');
    ConfigureReleases('Console.exe');
    GlobalUpdate.AssetType(TAssetType.atExe);
    CheckAndReport;

    Writeln('--- Exemplo 6: Modo Releases sem nome de asset (atAuto) ---');
    Writeln('(Pega o primeiro .zip ou, se nao houver, o primeiro .exe.');
    Writeln(' Use somente quando a release tiver um unico asset por extensao)');
    ConfigureReleases('');
    CheckAndReport;

    Writeln('--- Exemplo 7: Ultimas versoes em JSON ---');
    Writeln('(canRevert = da para voltar com RevertRelease)');
    ConfigureReleases('Console.zip');
    Writeln(GlobalUpdate.GetReleasesJSON);
    if GlobalUpdate.CheckFailed then
      Writeln('Falha na consulta. Verifique a conexao, o token e o repositorio.');
    Writeln('');

    Writeln('Pressione ENTER para sair...');
    Readln;

  except
    on E: Exception do
    begin
      Writeln('ERRO: ', E.Message);
      Readln;
    end;
  end;
end.