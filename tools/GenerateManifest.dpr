program GenerateManifest;

{$APPTYPE CONSOLE}

{$R *.res}

uses
  System.SysUtils,
  System.Classes,
  System.DateUtils,
  System.IOUtils,
  System.Hash,
  System.JSON,
  System.Zip,
  HDUpdate.Core.Types in '..\core\src\core\HDUpdate.Core.Types.pas',
  HDUpdate.Core.Signature in '..\core\src\core\HDUpdate.Core.Signature.pas';

const
  cMANIFEST  = 'manifest.json';
  cSIGNATURE = 'manifest.sig';
  cPRIVATE   = '.private';
  cPUBLIC    = '.public';

type
  EUsage = class(Exception);

procedure ShowUsage;
begin
  WriteLn('Injetar manifest.json no zip:');
  WriteLn('  GenerateManifest <arquivo.zip>');
  WriteLn('Gerar apenas o arquivo externo:');
  WriteLn('  GenerateManifest <arquivo.zip> <manifest.json>');
  WriteLn('Criar um par de chaves (uma unica vez por app):');
  WriteLn('  GenerateManifest --new-key <nome>');
  WriteLn('Injetar manifest assinado no zip:');
  WriteLn('  GenerateManifest <arquivo.zip> --app <nome> --version <x.y.z> --sign <nome.private>');
end;

procedure NewKey(const AName: string);
var
  LPrivate, LPublic: string;
begin
  // Sobrescrever a chave privada impediria os apps ja instalados de atualizar
  if FileExists(AName + cPRIVATE) or FileExists(AName + cPUBLIC) then
    raise Exception.Create('Ja existe uma chave com este nome: ' + AName);
  THDSignature.NewKeyPair(LPrivate, LPublic);
  TFile.WriteAllText(AName + cPRIVATE, LPrivate, TEncoding.ASCII);
  TFile.WriteAllText(AName + cPUBLIC, LPublic, TEncoding.ASCII);
  WriteLn('Chave privada: ' + AName + cPRIVATE);
  WriteLn('  Guarde com backup offline. Nunca publique nem coloque no repositorio.');
  WriteLn('Chave publica: ' + AName + cPUBLIC);
  WriteLn('  Use no app: .PublicKeys([''' + LPublic + '''])');
end;

// Manifest e assinatura anteriores: nao entram nos hashes e sao substituidos
function IsControlFile(const AName: string): Boolean;
begin
  Result := SameText(AName, cMANIFEST) or SameText(AName, cSIGNATURE);
end;

function BuildManifest(AZip: TZipFile; const AApp, AVersion: string): TBytes;
var
  LManifest, LFiles: TJSONObject;
  LStream: TStream;
  LHeader: TZipHeader;
  LName, LHash: string;
  I: Integer;
begin
  LManifest := TJSONObject.Create;
  try
    LManifest.AddPair('version', '1.0'); // versao do formato do manifest
    if AApp <> '' then
    begin
      LManifest.AddPair('app', AApp);
      LManifest.AddPair('appVersion', AVersion);
    end;
    LManifest.AddPair('generated', DateToISO8601(TTimeZone.Local.ToUniversalTime(Now)));
    LFiles := TJSONObject.Create;
    LManifest.AddPair('files', LFiles);

    for I := 0 to AZip.FileCount - 1 do
    begin
      LName := AZip.FileName[I];
      if IsControlFile(LName) or LName.EndsWith('/') then
        Continue;
      if LName.EndsWith(cPRIVATE, True) then
        raise Exception.Create('O zip contem uma chave privada: ' + LName);

      AZip.Read(I, LStream, LHeader);
      try
        LStream.Position := 0;
        LHash := THashSHA2.GetHashString(LStream).ToLower;
      finally
        LStream.Free;
      end;
      LFiles.AddPair(LName, 'sha256:' + LHash);
      WriteLn('  ' + LName + ' -> sha256:' + LHash);
    end;
    WriteLn('Total de arquivos no manifest: ' + LFiles.Count.ToString);

    // UTF-8 sem BOM. A assinatura e calculada sobre exatamente estes bytes
    Result := TEncoding.UTF8.GetBytes(LManifest.Format);
  finally
    LManifest.Free;
  end;
end;

// Copia o zip para um temporario com o novo manifest e so entao troca o original
procedure Inject(const AZipName: string; const AManifest: TBytes; const ASignature: string);
var
  LSource, LTarget: TZipFile;
  LStream: TStream;
  LHeader: TZipHeader;
  LTemp: string;
  I: Integer;
begin
  LTemp := AZipName + '.' + TGUID.NewGuid.ToString + '.tmp';
  try
    LSource := TZipFile.Create;
    LTarget := TZipFile.Create;
    try
      LSource.Open(AZipName, zmRead);
      LTarget.Open(LTemp, zmWrite);
      for I := 0 to LSource.FileCount - 1 do
      begin
        if IsControlFile(LSource.FileName[I]) or LSource.FileName[I].EndsWith('/') then
          Continue;
        LSource.Read(I, LStream, LHeader);
        try
          LStream.Position := 0;
          LTarget.Add(LStream, LSource.FileName[I], TZipCompression(LHeader.CompressionMethod));
        finally
          LStream.Free;
        end;
      end;
      LTarget.Add(AManifest, cMANIFEST, zcDeflate);
      if ASignature <> '' then
        LTarget.Add(TEncoding.ASCII.GetBytes(ASignature), cSIGNATURE, zcDeflate);
      LTarget.Close;
    finally
      LTarget.Free;
      LSource.Free;
    end;
    TFile.Delete(AZipName);
    TFile.Move(LTemp, AZipName);
  except
    // Se o original ja saiu, o temporario e a unica copia: preserva
    if FileExists(AZipName) and FileExists(LTemp) then
      TFile.Delete(LTemp);
    raise;
  end;
end;

procedure Run;
var
  LZipName, LOutput, LApp, LVersion, LKeyFile, LSignature, LArg: string;
  LZip: TZipFile;
  LManifest: TBytes;
  I: Integer;

  function NextValue: string;
  begin
    Inc(I);
    Result := ParamStr(I);
    if (Result = '') or Result.StartsWith('--') then
      raise EUsage.Create('Falta o valor de ' + LArg);
  end;

begin
  I := 1;
  while I <= ParamCount do
  begin
    LArg := ParamStr(I);
    if SameText(LArg, '--new-key') then
    begin
      if ParamCount <> 2 then
        raise EUsage.Create('--new-key deve ser usado sozinho');
      NewKey(NextValue);
      Exit;
    end
    else if SameText(LArg, '--app') then LApp := NextValue
    else if SameText(LArg, '--version') then LVersion := NextValue
    else if SameText(LArg, '--sign') then LKeyFile := NextValue
    else if LArg.StartsWith('--') then raise EUsage.Create('Opcao desconhecida: ' + LArg)
    else if LZipName = '' then LZipName := LArg
    else if LOutput = '' then LOutput := LArg
    else raise EUsage.Create('Parametro a mais: ' + LArg);
    Inc(I);
  end;

  if LZipName = '' then
    raise EUsage.Create('Informe o arquivo zip');
  if (LApp + LVersion + LKeyFile) <> '' then
  begin
    if (LApp = '') or (LVersion = '') or (LKeyFile = '') then
      raise EUsage.Create('Para assinar informe --app, --version e --sign');
    if LOutput <> '' then
      raise EUsage.Create('O manifest assinado so pode ser injetado no zip');
    if TFileVersion.Create(LVersion) = TFileVersion.Create('') then
      raise EUsage.Create('Versao invalida: ' + LVersion);
  end;

  WriteLn('Gerando manifest para: ' + LZipName);
  LZip := TZipFile.Create;
  try
    LZip.Open(LZipName, zmRead);
    LManifest := BuildManifest(LZip, LApp, LVersion);
  finally
    LZip.Free;
  end;

  if LOutput <> '' then
  begin
    TFile.WriteAllBytes(LOutput, LManifest);
    WriteLn('Manifest salvo em: ' + LOutput);
    Exit;
  end;

  if LKeyFile <> '' then
    LSignature := THDSignature.Sign(LManifest, TFile.ReadAllText(LKeyFile));
  Inject(LZipName, LManifest, LSignature);
  if LSignature <> '' then
    WriteLn(Format('Manifest assinado (%s %s) injetado em: %s', [LApp, LVersion, LZipName]))
  else
    WriteLn('manifest.json injetado em: ' + LZipName);
end;

begin
  try
    Run;
  except
    on E: EUsage do
    begin
      WriteLn('ERRO: ' + E.Message);
      WriteLn('');
      ShowUsage;
      ExitCode := 1;
    end;
    on E: Exception do
    begin
      WriteLn('ERRO: ' + E.Message);
      ExitCode := 1;
    end;
  end;
end.
