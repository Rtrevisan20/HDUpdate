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
unit HDUpdate.Internet;

interface

uses
  HDUpdate.Core.Commons,
  HDUpdate.Core.Types,
  HDUpdate.Internet.Interfaces,
  System.Classes,
  System.DateUtils,
  System.Hash,
  System.IniFiles,
  System.JSON,
  System.Net.HttpClient,
  System.Net.UrlClient,
  System.SysUtils;

type
  TModelInternet = class(TInterfacedObject, IModelInternet)
  private
    FIniKeyName   : String;
    FGitAuth      : Boolean;
    FGitToken     : String;
    FGitRepo      : String;
    FGitUserName  : String;
    FGitIni       : String;
    FIni          : TMemIniFile;
    FVersionAtual : string;
    function GetIniFile : TMemIniFile; overload;
    function GetStream  : TMemoryStream; overload;
    function NewHttpClient: THttpClient;
    function GetApiText(const APath: string): string;
    function ParseRelease(AJson: TJSONObject): TGitHubRelease;
  protected
    function ParseReleases(const AText: string; out AReleases: TGitHubReleases): Boolean;
  public
    constructor Create;
    destructor Destroy; override;
    class function New: IModelInternet;

    function GetVersionUpdate(out AVersion: TFileVersion): boolean;

    function GetURLUpdateINI: string;
    function DowloadFile(aDownURL, APath: string; ADownloadProgress: TReceiveDataEventRef): Boolean;

    function  UpdateLog                  : string;
    procedure SetGitAuth    (aAuth       : Boolean = False);
    procedure SetIniKeyName (aKeyName    : String);
    procedure SetGitToken   (aToken      : String);
    procedure SetGitRepo    (aRepository : String);
    procedure SetGitUserName(aUserName   : String);
    procedure SetGitIni     (aGitIni       : String);
    procedure SetVersion    (aVersion    : String);
    // Releases (Item 8)
    function GetLatestRelease(out ARelease: TGitHubRelease): Boolean;
    // Ultimas 30 releases, na ordem da API
    function GetReleases(out AReleases: TGitHubReleases): Boolean;
    function GetReleaseAssetUrl(const ARelease: TGitHubRelease; const AAssetName: string;
                                out AUrl: string; out ADigest: string;
                                const AType: TAssetType = TAssetType.atAuto): Boolean;

    end;

var
  ProxySettings: TProxySettings;
  // Timeouts HTTP em ms. O de resposta vale por leitura, nao para o download inteiro.
  HttpConnectionTimeout : Integer = 15000;
  HttpResponseTimeout   : Integer = 60000;

implementation

uses
  HDUpdate.Core.Utils,
  HDUpdate.Internet.HttpClientHook,
  System.Generics.Collections;

// Retorna o JSON apenas quando o conteudo for um objeto (evita EInvalidCast em arrays)
function ParseJSONObjectSafe(const AJsonText: string): TJSONObject;
var
  LVal: TJSONValue;
begin
  Result := nil;
  LVal := TJSONObject.ParseJSONValue(AJsonText);
  try
    if LVal is TJSONObject then
      Result := TJSONObject(LVal)
    else
      LVal.Free;
  except
    LVal.Free;
  end;
end;

// Ponto unico de configuracao do cliente: proxy, timeouts e token
function TModelInternet.NewHttpClient: THttpClient;
begin
  Result := THttpClient.Create;
  Result.ProxySettings     := ProxySettings;
  Result.ConnectionTimeout := HttpConnectionTimeout;
  Result.ResponseTimeout   := HttpResponseTimeout;
  if FGitAuth then // Se for repositorio privado precisa do token
    Result.CustHeaders.Add('Authorization', 'Bearer ' + FGitToken);
end;

constructor TModelInternet.Create;
begin

end;

destructor TModelInternet.Destroy;
begin
  if Assigned(FIni) then
    FIni.Free;
  inherited;
end;

{$HINTS OFF}
function TModelInternet.DowloadFile(aDownURL, APath: string; ADownloadProgress: TReceiveDataEventRef): Boolean;
var
  FHttp     : THttpClient;
  FStream   : TStream;
  FHook     : IHttpClientHook;
  FResponse : IHTTPResponse;
  FTime     : Cardinal;
begin
  Result  := False;
  FTime   := 0;
  FHook   := THttpClientHook.New;
  FHook.ResiveDataProc(
   procedure(ALength, AProgress: Int64; var AAbort: Boolean)
    begin
      if (FTime < TThread.GetTickCount) or (ALength = AProgress) then
      begin
        ADownloadProgress(ALength, AProgress, AAbort);
        FTime := TThread.GetTickCount + 1000 div 30; // 30 per second
      end;
    end);
  FStream := TFileStream.Create(APath, fmCreate);
    try
      FHttp := NewHttpClient;
      // Item 9.4: o endpoint de asset da API exige Accept: application/octet-stream
      if aDownURL.Contains('/releases/assets/') then
        FHttp.CustHeaders.Add('Accept', 'application/octet-stream');
      FHttp.OnReceiveData := FHook.ResiveDataProc;
        try
          try
            FResponse := FHttp.Get(aDownURL, FStream);
            Result := Assigned(FResponse) and (FResponse.StatusCode >= 200) and (FResponse.StatusCode <= 299) and (FStream.Size > 0);
          except
            // Qualquer falha: segue para apagar o arquivo parcial
            Result := False;
          end;
        finally
          FHttp.Free;
        end;
    finally
      FStream.Free;
    end;

  // Item 9.4: nao deixa arquivo parcial (ex.: pagina HTML de 404) com extensao de asset
  if not Result and FileExists(APath) then
    DeleteFile(APath);
end;
{$HINTS ON}

function TModelInternet.GetStream: TMemoryStream;
var
  FHttp        : THttpClient;
  FIniStream   : TMemoryStream;
  FDownload    : TMemoryStream;
  FUrl         : string;
  FReader      : TStreamReader;
  FJson        : TJSONObject;
  FRes         : IHTTPResponse;
  LJsonText    : string;
  LDownloadUrl : string;
begin
  Result     := nil;
  FJson      := nil;
  FIniStream := TMemoryStream.Create;
  try
    try
      FUrl  := cBASEURL+FGitUserName+'/'+FGitRepo+cCONTENTS+FGitIni;
      FHttp := NewHttpClient;
      try
        FRes := FHttp.Get(FUrl, FIniStream);
        if (FRes.StatusCode < 200) or (FRes.StatusCode > 299) then
          raise Exception.Create('Não foi possível conectar ao servidor!');

        FIniStream.Position := 0;
        FReader := TStreamReader.Create(FIniStream, TEncoding.UTF8, True);
        try
          LJsonText := FReader.ReadToEnd;
        finally
          FReader.Free;
        end;

        FJson := ParseJSONObjectSafe(LJsonText);
        if FJson = nil then Exit;

        LDownloadUrl := FJson.GetValue<string>(cDOWNLOAD_URL);
        if LDownloadUrl = '' then Exit;

        FDownload := TMemoryStream.Create;
        try
          FRes := FHttp.Get(LDownloadUrl, FDownload);
          if (FRes.StatusCode >= 200) and (FRes.StatusCode <= 299) and (FDownload.Size > 0) then
          begin
            FDownload.Position := 0;
            Result    := FDownload;
            FDownload := nil; // ownership passa para Result
          end;
        finally
          FDownload.Free;
        end;
      finally
        FHttp.Free;
      end;
    except
      FreeAndNil(Result);
    end;
  finally
    FreeAndNil(FIniStream);
    FreeAndNil(FJson);
  end;
end;

function TModelInternet.GetURLUpdateINI: string;
var
  FPathDownload : string;
  FHttp         : THttpClient;
  FStream       : TMemoryStream;
  FUrl          : string;
  FReader       : TStreamReader;
  FJson         : TJSONObject;
  FRes          : IHTTPResponse;
begin
  Result := '';
  FJson  := nil;

  TMonitor.Enter(Self);
  try
    if not Assigned(FIni) then
      FIni := GetIniFile;
    if FIni = nil then
      Exit;
    FPathDownload := FIni.ReadString(FIniKeyName, 'Download', '');
  finally
    TMonitor.Exit(Self);
  end;

  FUrl          := cBASEURL+FGitUserName+'/'+FGitRepo+cCONTENTS+FPathDownload;
  FHttp         := NewHttpClient;
  FStream       := TMemoryStream.Create;
  try
   try
    FRes := FHttp.Get(FUrl, FStream);
    if (FRes.StatusCode >= 200) and (FRes.StatusCode <= 299) and (FStream.Size > 0) then
    begin
      FStream.Position := 0;
      FReader := TStreamReader.Create(FStream, TEncoding.UTF8, True);
      try
        FJson := ParseJSONObjectSafe(FReader.ReadToEnd);
      finally
        FReader.Free;
      end;
      if FJson <> nil then
        Result := FJson.GetValue<string>(cDOWNLOAD_URL, '');
    end;
   except
     Result := ''; // falha de rede: o chamador trata como erro de conexao
   end;
  finally
    FHttp.Free;
    FStream.Free;
    FJson.Free;
  end;
end;

// Le a versao publicada no ini. True = versao lida (quem chama compara com a atual).
// Sempre baixa o ini de novo: com o cache, um app aberto ha dias nunca via a versao nova.
function TModelInternet.GetVersionUpdate(out AVersion: TFileVersion) : boolean;
var
  LVersion: string;
begin
  LVersion := '';
  TMonitor.Enter(Self);
  try
    FreeAndNil(FIni);
    FIni := GetIniFile;
    if FIni <> nil then
      LVersion := FIni.ReadString(FIniKeyName, 'Version', '');
  finally
    TMonitor.Exit(Self);
  end;
  AVersion := TFileVersion.Create(LVersion);
  Result   := LVersion <> '';
end;

function TModelInternet.GetIniFile: TMemIniFile;
var
  FStream: TMemoryStream;
  FStrings: TStringList;
begin
  Result    := nil;
  FStream   := GetStream;
  if FStream = nil then Exit;
  try
    FStrings := TStringList.Create;
    try
      FStream.Position := 0;
      FStrings.LoadFromStream(FStream, TEncoding.UTF8);
      Result := TMemIniFile.Create('');
      Result.SetStrings(FStrings);
    finally
      FStrings.Free;
    end;
  finally
    FStream.Free;
  end;
end;

class function TModelInternet.New: IModelInternet;
begin
  Result := Self.Create;
end;

procedure TModelInternet.SetGitAuth(aAuth: Boolean = False);
begin
  FGitAuth := aAuth;
end;

procedure TModelInternet.SetIniKeyName(aKeyName: String);
begin
  FIniKeyName := aKeyName;
end;

procedure TModelInternet.SetVersion(aVersion: String);
begin
  FVersionAtual := aVersion;
end;

function TModelInternet.UpdateLog: string;
begin
  TMonitor.Enter(Self);
  try
    if not Assigned(FIni) then
      FIni := GetIniFile;
    if FIni = nil then
      Exit('');
    Result := FIni.ReadString(FIniKeyName, 'Log', '');
  finally
    TMonitor.Exit(Self);
  end;
end;

procedure TModelInternet.SetGitIni(aGitIni: String);
begin
  FGitIni := aGitIni;
end;

procedure TModelInternet.SetGitRepo(aRepository: String);
begin
  FGitRepo := aRepository;
end;

procedure TModelInternet.SetGitToken(aToken: String);
begin
  FGitToken := aToken;
end;

procedure TModelInternet.SetGitUserName(aUserName: String);
begin
  FGitUserName := aUserName;
end;


{ GitHub Releases (Item 8) }

const
  cRELEASES_API = '/releases';

// GET em cBASEURL/usuario/repo + APath. '' = falha de rede ou resposta sem sucesso
function TModelInternet.GetApiText(const APath: string): string;
var
  LHttp: THttpClient;
  LStream: TMemoryStream;
  LReader: TStreamReader;
  LResponse: IHTTPResponse;
begin
  Result := '';
  LHttp := NewHttpClient;
  LStream := TMemoryStream.Create;
  try
    try
      LResponse := LHttp.Get(cBASEURL + FGitUserName + '/' + FGitRepo + APath, LStream);
      if (LResponse.StatusCode < 200) or (LResponse.StatusCode > 299) then Exit;
      LStream.Position := 0;
      LReader := TStreamReader.Create(LStream, TEncoding.UTF8, True);
      try
        Result := LReader.ReadToEnd;
      finally
        LReader.Free;
      end;
    except
      Result := ''; // o chamador trata como erro de conexao
    end;
  finally
    LHttp.Free;
    LStream.Free;
  end;
end;

function TModelInternet.ParseRelease(AJson: TJSONObject): TGitHubRelease;
var
  LAssets: TJSONArray;
  LAsset: TJSONObject;
  I: Integer;
begin
  Result := Default(TGitHubRelease);
  Result.TagName    := AJson.GetValue<string>('tag_name', '');
  Result.Name       := AJson.GetValue<string>('name', '');
  Result.Body       := AJson.GetValue<string>('body', '');
  Result.Prerelease := AJson.GetValue<Boolean>('prerelease', False);
  Result.Draft      := AJson.GetValue<Boolean>('draft', False);
  if not TryISO8601ToDate(AJson.GetValue<string>('published_at', ''), Result.PublishedAt) then
    Result.PublishedAt := 0;

  if not AJson.TryGetValue<TJSONArray>('assets', LAssets) then Exit;
  SetLength(Result.Assets, LAssets.Count);
  for I := 0 to LAssets.Count - 1 do
  begin
    if not (LAssets.Items[I] is TJSONObject) then Continue;
    LAsset := TJSONObject(LAssets.Items[I]);
    Result.Assets[I].Name               := LAsset.GetValue<string>('name', '');
    Result.Assets[I].BrowserDownloadUrl := LAsset.GetValue<string>('browser_download_url', '');
    Result.Assets[I].DigestSHA256       := LAsset.GetValue<string>('digest', '');
    Result.Assets[I].Size               := LAsset.GetValue<Int64>('size', 0);
    // Item 9.4: repositorio privado nao aceita browser_download_url com token (404).
    // O endpoint da API com Accept: application/octet-stream responde 200.
    Result.Assets[I].Id := LAsset.GetValue<Int64>('id', 0);
    if Result.Assets[I].Id > 0 then
      Result.Assets[I].ApiAssetUrl := Format('%s%s/%s/releases/assets/%d',
        [cBASEURL, FGitUserName, FGitRepo, Result.Assets[I].Id]);
  end;
end;

function TModelInternet.GetLatestRelease(out ARelease: TGitHubRelease): Boolean;
var
  LJson: TJSONObject;
begin
  Result := False;
  ARelease := Default(TGitHubRelease);
  LJson := ParseJSONObjectSafe(GetApiText(cRELEASES_API + '/latest'));
  if LJson = nil then Exit;
  try
    try
      ARelease := ParseRelease(LJson);
      Result := True;
    except
      ARelease := Default(TGitHubRelease); // JSON inesperado
    end;
  finally
    LJson.Free;
  end;
end;

function TModelInternet.GetReleases(out AReleases: TGitHubReleases): Boolean;
begin
  Result := ParseReleases(GetApiText(cRELEASES_API + '?per_page=30'), AReleases);
end;

// False = o texto nao e uma lista de releases (falha de rede, erro da API)
function TModelInternet.ParseReleases(const AText: string; out AReleases: TGitHubReleases): Boolean;
var
  LJson: TJSONValue;
  LItem: TJSONValue;
begin
  AReleases := nil;
  LJson := TJSONObject.ParseJSONValue(AText);
  try
    Result := LJson is TJSONArray;
    if not Result then Exit;
    try
      for LItem in TJSONArray(LJson) do
        if LItem is TJSONObject then
          AReleases := AReleases + [ParseRelease(TJSONObject(LItem))];
    except
      AReleases := nil;
      Result := False;
    end;
  finally
    LJson.Free;
  end;
end;

function TModelInternet.GetReleaseAssetUrl(const ARelease: TGitHubRelease; const AAssetName: string;
                                           out AUrl: string; out ADigest: string;
                                           const AType: TAssetType): Boolean;
var
  LAsset: TGitHubAsset;
begin
  Result := False;
  AUrl   := '';
  ADigest := '';

  LAsset := ARelease.FindAsset(AAssetName, AType);
  if not LAsset.IsEmpty then
  begin
    // Item 9.4: prefere o endpoint da API (token) e usa a URL web apenas como fallback
    if LAsset.ApiAssetUrl <> '' then
      AUrl := LAsset.ApiAssetUrl
    else
      AUrl := LAsset.BrowserDownloadUrl;
    ADigest  := LAsset.DigestSHA256;
    Result   := AUrl <> '';
  end;
end;

end.
