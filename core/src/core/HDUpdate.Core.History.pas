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
unit HDUpdate.Core.History;

// Volta de versao e novidades: lista de releases em JSON e o que fica guardado no computador.
//
// Um arquivo por versao: a permissao padrao do ProgramData deixa cada usuario do Windows criar
// arquivos, mas nao alterar os criados por outro.

interface

uses
  HDUpdate.Core.Types,
  System.SysUtils;

type
  TUpdateHistory = record
  private
    FShared: string; // versoes ignoradas e novidades: valem para o computador
    FUser: string;   // novidades ja vistas: valem para o usuario do Windows
  public
    constructor Create(const AInfo: TUpdateInfo);
    // Maior versao ignorada; 0.0.0.0 = nenhuma
    function  IgnoredVersion: TFileVersion;
    procedure Ignore(const AVersion: TFileVersion);
    procedure SaveNotes(const AVersion: TFileVersion; const ARelease: TGitHubRelease);
    // Novidades de AVersion em JSON, ou '' se nao ha o que mostrar. Marca como vistas
    function  TakeNotes(const AVersion: TFileVersion): string;
  end;

// Releases publicadas que tem o asset do app, da maior versao para a menor
function SelectReleases(const AAll: TGitHubReleases; const AAssetName: string;
  AAssetType: TAssetType): TGitHubReleases;
function ReleasesToJSON(const AReleases: TGitHubReleases; const AActual: TFileVersion;
  ACount: Integer): string;
// '1.1.19' ou 'v1.1.19'. Texto vazio ou com parte nao numerica e recusado
function TryParseVersion(const AText: string; out AVersion: TFileVersion): Boolean;

var
  // Pastas base; '' = %ProgramData% e %APPDATA%
  HistorySharedRoot: string = '';
  HistoryUserRoot  : string = '';

implementation

uses
  System.Classes,
  System.DateUtils,
  System.Generics.Collections,
  System.Generics.Defaults,
  System.IOUtils,
  System.JSON;

const
  cFOLDER  = 'HDUpdate';
  cIGNORED = 'ignored-';
  cNOTES   = 'notes-';
  cSEEN    = 'seen-';

function DateText(ADate: TDateTime): string;
begin
  if ADate = 0 then
    Result := ''
  else
    Result := FormatDateTime('yyyy"-"mm"-"dd', TTimeZone.Local.ToLocalTime(ADate));
end;

function TryParseVersion(const AText: string; out AVersion: TFileVersion): Boolean;
var
  LText, LPart: string;
  LParts: TArray<string>;
  LSuffix, LValue: Integer;
begin
  AVersion := Default(TFileVersion);
  LText := AText.Trim;
  if LText.StartsWith('v', True) then
    LText := LText.Substring(1);
  LSuffix := LText.IndexOfAny(['-', '+']);
  if LSuffix >= 0 then
    LText := LText.Substring(0, LSuffix);
  LParts := LText.Split(['.']);
  if (Length(LParts) = 0) or (Length(LParts) > 4) then Exit(False);
  for LPart in LParts do
    if not TryStrToInt(LPart, LValue) or (LValue < 0) or (LValue > High(Word)) then Exit(False);
  AVersion := TFileVersion.Create(LText);
  Result := True;
end;

function SelectReleases(const AAll: TGitHubReleases; const AAssetName: string;
  AAssetType: TAssetType): TGitHubReleases;
var
  LRelease: TGitHubRelease;
  LVersion: TFileVersion;
begin
  Result := nil;
  for LRelease in AAll do
    if not LRelease.Draft and not LRelease.Prerelease and
       TryParseVersion(LRelease.TagName, LVersion) and
       not LRelease.FindAsset(AAssetName, AAssetType).IsEmpty then
      Result := Result + [LRelease];

  TArray.Sort<TGitHubRelease>(Result, TComparer<TGitHubRelease>.Construct(
    function(const L, R: TGitHubRelease): Integer
    begin
      if L.GetVersion > R.GetVersion then Result := -1
      else if L.GetVersion < R.GetVersion then Result := 1
      else Result := 0;
    end));
end;

function ReleasesToJSON(const AReleases: TGitHubReleases; const AActual: TFileVersion;
  ACount: Integer): string;
var
  LArray: TJSONArray;
  LItem: TJSONObject;
  I: Integer;
begin
  LArray := TJSONArray.Create;
  try
    for I := 0 to High(AReleases) do
    begin
      if I >= ACount then Break;
      LItem := TJSONObject.Create;
      LArray.AddElement(LItem);
      LItem.AddPair('version', AReleases[I].VersionText);
      LItem.AddPair('tag',     AReleases[I].TagName);
      LItem.AddPair('name',    AReleases[I].Name);
      LItem.AddPair('date',    DateText(AReleases[I].PublishedAt));
      LItem.AddPair('notes',   AReleases[I].Body);
      LItem.AddPair('installed', TJSONBool.Create(AReleases[I].GetVersion = AActual));
      LItem.AddPair('canRevert', TJSONBool.Create(AReleases[I].GetVersion < AActual));
    end;
    Result := LArray.ToJSON;
  finally
    LArray.Free;
  end;
end;

// Falha ao gravar nunca interrompe a atualizacao: no pior caso o aviso reaparece
procedure TryWrite(const AFileName, AText: string);
begin
  try
    ForceDirectories(ExtractFileDir(AFileName));
    TFile.WriteAllBytes(AFileName, TEncoding.UTF8.GetBytes(AText));
  except
    on E: Exception do; // sem permissao, disco cheio, arquivo de outro usuario
  end;
end;

{ TUpdateHistory }

constructor TUpdateHistory.Create(const AInfo: TUpdateInfo);
var
  LKey, LShared, LUser: string;
  LChar: Char;
begin
  LKey := AInfo.AppId.Trim;
  if LKey = '' then
    LKey := AInfo.GitUserName + '_' + AInfo.GitRepo + '_' +
            ChangeFileExt(ExtractFileName(ParamStr(0)), '');
  for LChar in TPath.GetInvalidFileNameChars do
    LKey := LKey.Replace(LChar, '_');
  if LKey.Trim(['.', ' ']) = '' then
    LKey := '_';

  LShared := HistorySharedRoot;
  if LShared = '' then LShared := TPath.GetPublicPath; // %ProgramData%
  LUser := HistoryUserRoot;
  if LUser = '' then LUser := TPath.GetHomePath;       // %APPDATA%

  FShared := IncludeTrailingPathDelimiter(TPath.Combine(TPath.Combine(LShared, cFOLDER), LKey));
  FUser   := IncludeTrailingPathDelimiter(TPath.Combine(TPath.Combine(LUser, cFOLDER), LKey));
end;

function TUpdateHistory.IgnoredVersion: TFileVersion;
var
  LSearch: TSearchRec;
  LVersion: TFileVersion;
begin
  Result := Default(TFileVersion);
  if FindFirst(FShared + cIGNORED + '*', faAnyFile, LSearch) <> 0 then Exit;
  try
    repeat
      if TryParseVersion(string(LSearch.Name).Substring(Length(cIGNORED)), LVersion) and
         (LVersion > Result) then
        Result := LVersion;
    until FindNext(LSearch) <> 0;
  finally
    FindClose(LSearch);
  end;
end;

procedure TUpdateHistory.Ignore(const AVersion: TFileVersion);
begin
  TryWrite(FShared + cIGNORED + AVersion.ToString, '');
end;

procedure TUpdateHistory.SaveNotes(const AVersion: TFileVersion; const ARelease: TGitHubRelease);
var
  LJson: TJSONObject;
begin
  if ARelease.Body.Trim = '' then Exit;
  LJson := TJSONObject.Create;
  try
    if ARelease.TagName <> '' then
      LJson.AddPair('version', ARelease.VersionText)
    else
      LJson.AddPair('version', AVersion.ToString); // modo classico
    LJson.AddPair('name',  ARelease.Name);
    LJson.AddPair('date',  DateText(ARelease.PublishedAt));
    LJson.AddPair('notes', ARelease.Body);
    TryWrite(FShared + cNOTES + AVersion.ToString + '.json', LJson.ToJSON);
  finally
    LJson.Free;
  end;
end;

function TUpdateHistory.TakeNotes(const AVersion: TFileVersion): string;
var
  LNotes, LSeen: string;
  LJson: TJSONValue;
begin
  Result := '';
  LNotes := FShared + cNOTES + AVersion.ToString + '.json';
  LSeen  := FUser + cSEEN + AVersion.ToString;
  if not FileExists(LNotes) or FileExists(LSeen) then Exit;
  if AVersion <= IgnoredVersion then Exit; // o usuario voltou para esta versao

  try
    Result := TEncoding.UTF8.GetString(TFile.ReadAllBytes(LNotes));
  except
    on E: Exception do Exit('');
  end;
  LJson := TJSONObject.ParseJSONValue(Result);
  try
    if not (LJson is TJSONObject) then Exit('');
  finally
    LJson.Free;
  end;
  TryWrite(LSeen, '');
end;

end.
