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
unit HDUpdate.Core.Signature;

// Assinatura do manifest: ECDSA P-256 + SHA-256 pela CNG (bcrypt.dll, nativa do Windows).
// Chaves e assinatura trafegam em Base64. A chave privada so e usada pela ferramenta
// tools\GenerateManifest; o app recebe apenas a chave publica.

interface

uses
  System.SysUtils;

type
  EHDSignature = class(Exception);

  THDSignature = class sealed
  public
    class procedure NewKeyPair(out APrivateKey, APublicKey: string); static;
    class function Sign(const AData: TBytes; const APrivateKey: string): string; static;
    /// False para assinatura, chave ou dados invalidos. Nunca levanta excecao.
    class function Verify(const AData: TBytes; const ASignature, APublicKey: string): Boolean; static;
  end;

implementation

uses
  Winapi.Windows,
  System.Hash,
  System.NetEncoding;

const
  cBCRYPT        = 'bcrypt.dll';
  cALGORITHM     = 'ECDSA_P256';
  cPUBLIC_BLOB   = 'ECCPUBLICBLOB';
  cPRIVATE_BLOB  = 'ECCPRIVATEBLOB';
  cPUBLIC_MAGIC  = $31534345; // 'ECS1'
  cPRIVATE_MAGIC = $32534345; // 'ECS2'
  cPUBLIC_SIZE   = 72;        // cabecalho (8) + X (32) + Y (32)
  cPRIVATE_SIZE  = 104;       // publica + d (32)
  cSIGNATURE_SIZE = 64;       // r (32) + s (32)

function BCryptOpenAlgorithmProvider(out AAlg: THandle; AAlgId, AImpl: PWideChar; AFlags: ULONG): Integer; stdcall; external cBCRYPT;
function BCryptCloseAlgorithmProvider(AAlg: THandle; AFlags: ULONG): Integer; stdcall; external cBCRYPT;
function BCryptGenerateKeyPair(AAlg: THandle; out AKey: THandle; ALength, AFlags: ULONG): Integer; stdcall; external cBCRYPT;
function BCryptFinalizeKeyPair(AKey: THandle; AFlags: ULONG): Integer; stdcall; external cBCRYPT;
function BCryptExportKey(AKey, AExportKey: THandle; ABlobType: PWideChar; AOutput: PByte; ASize: ULONG; out AResult: ULONG; AFlags: ULONG): Integer; stdcall; external cBCRYPT;
function BCryptImportKeyPair(AAlg, AImportKey: THandle; ABlobType: PWideChar; out AKey: THandle; AInput: PByte; ASize, AFlags: ULONG): Integer; stdcall; external cBCRYPT;
function BCryptDestroyKey(AKey: THandle): Integer; stdcall; external cBCRYPT;
function BCryptSignHash(AKey: THandle; APadding: Pointer; AInput: PByte; AInputSize: ULONG; AOutput: PByte; AOutputSize: ULONG; out AResult: ULONG; AFlags: ULONG): Integer; stdcall; external cBCRYPT;
function BCryptVerifySignature(AKey: THandle; APadding: Pointer; AHash: PByte; AHashSize: ULONG; ASignature: PByte; ASignatureSize, AFlags: ULONG): Integer; stdcall; external cBCRYPT;

procedure CheckStatus(AStatus: Integer; const AStep: string);
begin
  if AStatus <> 0 then
    raise EHDSignature.CreateFmt('Falha criptografica em %s (0x%.8x)', [AStep, Cardinal(AStatus)]);
end;

function Encode(const ABytes: TBytes): string;
begin
  // O encoder padrao quebra a linha a cada 76 caracteres
  Result := TNetEncoding.Base64.EncodeBytesToString(ABytes).Replace(#13, '').Replace(#10, '');
end;

function DecodeKey(const AKey: string; ASize: Integer; AMagic: Cardinal): TBytes;
begin
  Result := TNetEncoding.Base64.DecodeStringToBytes(AKey.Trim);
  if (Length(Result) <> ASize) or (PCardinal(@Result[0])^ <> AMagic) then
    raise EHDSignature.Create('Chave invalida');
end;

function HashOf(const AData: TBytes): TBytes;
var
  LHash: THashSHA2;
begin
  LHash := THashSHA2.Create;
  LHash.Update(AData);
  Result := LHash.HashAsBytes;
end;

function ExportKey(AKey: THandle; const ABlobType: string; ASize: Integer): string;
var
  LBlob: TBytes;
  LSize: ULONG;
begin
  SetLength(LBlob, ASize);
  CheckStatus(BCryptExportKey(AKey, 0, PWideChar(ABlobType), @LBlob[0], ASize, LSize, 0), 'BCryptExportKey');
  Result := Encode(LBlob);
end;

class procedure THDSignature.NewKeyPair(out APrivateKey, APublicKey: string);
var
  LAlg, LKey: THandle;
begin
  CheckStatus(BCryptOpenAlgorithmProvider(LAlg, cALGORITHM, nil, 0), 'BCryptOpenAlgorithmProvider');
  try
    CheckStatus(BCryptGenerateKeyPair(LAlg, LKey, 256, 0), 'BCryptGenerateKeyPair');
    try
      CheckStatus(BCryptFinalizeKeyPair(LKey, 0), 'BCryptFinalizeKeyPair');
      APrivateKey := ExportKey(LKey, cPRIVATE_BLOB, cPRIVATE_SIZE);
      APublicKey  := ExportKey(LKey, cPUBLIC_BLOB, cPUBLIC_SIZE);
    finally
      BCryptDestroyKey(LKey);
    end;
  finally
    BCryptCloseAlgorithmProvider(LAlg, 0);
  end;
end;

class function THDSignature.Sign(const AData: TBytes; const APrivateKey: string): string;
var
  LAlg, LKey: THandle;
  LBlob, LHash, LSignature: TBytes;
  LSize: ULONG;
begin
  LBlob := DecodeKey(APrivateKey, cPRIVATE_SIZE, cPRIVATE_MAGIC);
  LHash := HashOf(AData);
  SetLength(LSignature, cSIGNATURE_SIZE);
  CheckStatus(BCryptOpenAlgorithmProvider(LAlg, cALGORITHM, nil, 0), 'BCryptOpenAlgorithmProvider');
  try
    CheckStatus(BCryptImportKeyPair(LAlg, 0, cPRIVATE_BLOB, LKey, @LBlob[0], Length(LBlob), 0), 'BCryptImportKeyPair');
    try
      CheckStatus(BCryptSignHash(LKey, nil, @LHash[0], Length(LHash), @LSignature[0], Length(LSignature), LSize, 0), 'BCryptSignHash');
    finally
      BCryptDestroyKey(LKey);
    end;
  finally
    BCryptCloseAlgorithmProvider(LAlg, 0);
  end;
  Result := Encode(LSignature);
end;

class function THDSignature.Verify(const AData: TBytes; const ASignature, APublicKey: string): Boolean;
var
  LAlg, LKey: THandle;
  LBlob, LHash, LSignature: TBytes;
begin
  Result := False;
  try
    LBlob := DecodeKey(APublicKey, cPUBLIC_SIZE, cPUBLIC_MAGIC);
    LSignature := TNetEncoding.Base64.DecodeStringToBytes(ASignature.Trim);
    if Length(LSignature) <> cSIGNATURE_SIZE then
      Exit;
    LHash := HashOf(AData);
    CheckStatus(BCryptOpenAlgorithmProvider(LAlg, cALGORITHM, nil, 0), 'BCryptOpenAlgorithmProvider');
    try
      CheckStatus(BCryptImportKeyPair(LAlg, 0, cPUBLIC_BLOB, LKey, @LBlob[0], Length(LBlob), 0), 'BCryptImportKeyPair');
      try
        Result := BCryptVerifySignature(LKey, nil, @LHash[0], Length(LHash), @LSignature[0], Length(LSignature), 0) = 0;
      finally
        BCryptDestroyKey(LKey);
      end;
    finally
      BCryptCloseAlgorithmProvider(LAlg, 0);
    end;
  except
    Result := False; // chave ou assinatura malformada = nao confere
  end;
end;

end.
