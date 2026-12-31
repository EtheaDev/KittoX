{-------------------------------------------------------------------------------
   Copyright 2012-2026 Ethea S.r.l.

   Licensed under the Apache License, Version 2.0 (the "License");
   you may not use this file except in compliance with the License.
   You may obtain a copy of the License at

       http://www.apache.org/licenses/LICENSE-2.0

   Unless required by applicable law or agreed to in writing, software
   distributed under the License is distributed on an "AS IS" BASIS,
   WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
   See the License for the specific language governing permissions and
   limitations under the License.
-------------------------------------------------------------------------------}

/// <summary>
///  Encryption of data kept in a database: AES-256-GCM with a key of 32
///  bytes. An encrypted value is the text "v1:" followed by the base64 of
///  nonce (12 bytes), tag (16 bytes) and ciphertext. The tag makes any change
///  to the value, or a different key, fail the decryption.
///
///  On Windows it runs on CNG (bcrypt.dll), elsewhere on OpenSSL (libcrypto,
///  1.0.1 or later): the format is the same, so a database encrypted on one
///  reads on the other. Not DPAPI: a database is restored on other computers,
///  so the key is kept with the installation (EF.Secrets), apart from the
///  backups.
/// </summary>
unit EF.Crypto;

{$I EF.Defines.inc}

interface

uses
  System.SysUtils,
  EF.Types;

type
  /// <summary>An encryption or decryption that failed: a wrong or missing
  /// key, a value altered or not encrypted with this format.</summary>
  EEFCryptoError = class(EEFError);

  /// <summary>Which library does AES-GCM. cbPlatform: CNG on Windows,
  /// OpenSSL elsewhere. cbOpenSSL: OpenSSL everywhere (the tests use it to
  /// check that the two agree).</summary>
  TEFCryptoBackend = (cbPlatform, cbOpenSSL);

const
  /// <summary>The prefix of an encrypted value.</summary>
  EF_ENCRYPTED_DATA_PREFIX = 'v1:';
  /// <summary>Length of a data key, in bytes.</summary>
  EF_DATA_KEY_LENGTH = 32;

var
  /// <summary>The library in use. Leave it alone outside the tests.</summary>
  EFCryptoBackend: TEFCryptoBackend = cbPlatform;

/// <summary>True if AValue has the form of an encrypted value ("v1:...").
/// It says nothing of whether it decrypts.</summary>
function IsEncryptedData(const AValue: string): Boolean;

/// <summary>The key written in ABase64 (32 bytes in base64). Raises
/// EEFCryptoError if it is empty or not 32 bytes long.</summary>
function DecodeDataKey(const ABase64: string): TBytes;

/// <summary>A new random data key, in base64.</summary>
function GenerateDataKey: string;

/// <summary>AText (as UTF-8) encrypted with AKey: "v1:" + base64(nonce, tag,
/// ciphertext). Every call uses a new nonce, so the same text gives a
/// different value each time.</summary>
function EncryptData(const AText: string; const AKey: TBytes): string;

/// <summary>The inverse of EncryptData. Raises EEFCryptoError if AData is
/// not an encrypted value, was altered, or was encrypted with another
/// key.</summary>
function DecryptData(const AData: string; const AKey: TBytes): string;

/// <summary>True if OpenSSL (libcrypto) can be loaded here.</summary>
function IsOpenSSLAvailable: Boolean;

implementation

uses
  System.NetEncoding,
  System.SyncObjs,
  {$IFDEF MSWINDOWS}
  Winapi.Windows,
  {$ENDIF}
  EF.Localization,
  EF.Sys;

const
  NONCE_LENGTH = 12;
  TAG_LENGTH = 16;

function IsEncryptedData(const AValue: string): Boolean;
begin
  Result := AValue.StartsWith(EF_ENCRYPTED_DATA_PREFIX);
end;

function DecodeDataKey(const ABase64: string): TBytes;
begin
  if Trim(ABase64) = '' then
    raise EEFCryptoError.Create(_('The data key is missing.'));
  try
    Result := TNetEncoding.Base64.DecodeStringToBytes(Trim(ABase64));
  except
    SetLength(Result, 0);
  end;
  if Length(Result) <> EF_DATA_KEY_LENGTH then
    raise EEFCryptoError.CreateFmt(_('The data key is not valid: it must be %d bytes in base64.'),
      [EF_DATA_KEY_LENGTH]);
end;

function RandomBytes(const ACount: Integer): TBytes;
begin
  SetLength(Result, ACount);
  if ACount > 0 then
    EFSys.GetRandomBytes(Result[0], ACount);
end;

function GenerateDataKey: string;
begin
  Result := TNetEncoding.Base64.EncodeBytesToString(RandomBytes(EF_DATA_KEY_LENGTH));
end;

{$IFDEF MSWINDOWS}

{ CNG }

type
  // BCRYPT_AUTHENTICATED_CIPHER_MODE_INFO (bcrypt.h), version 1.
  TBCryptAuthInfo = record
    cbSize: ULONG;
    dwInfoVersion: ULONG;
    pbNonce: PByte;
    cbNonce: ULONG;
    pbAuthData: PByte;
    cbAuthData: ULONG;
    pbTag: PByte;
    cbTag: ULONG;
    pbMacContext: PByte;
    cbMacContext: ULONG;
    cbAAD: ULONG;
    cbData: UInt64;
    dwFlags: ULONG;
  end;

function BCryptOpenAlgorithmProvider(out phAlgorithm: THandle; pszAlgId: PWideChar;
  pszImplementation: PWideChar; dwFlags: ULONG): Integer; stdcall; external 'bcrypt.dll';
function BCryptCloseAlgorithmProvider(hAlgorithm: THandle; dwFlags: ULONG): Integer; stdcall;
  external 'bcrypt.dll';
function BCryptSetProperty(hObject: THandle; pszProperty: PWideChar; pbInput: PByte;
  cbInput: ULONG; dwFlags: ULONG): Integer; stdcall; external 'bcrypt.dll';
function BCryptGenerateSymmetricKey(hAlgorithm: THandle; out phKey: THandle; pbKeyObject: PByte;
  cbKeyObject: ULONG; pbSecret: PByte; cbSecret: ULONG; dwFlags: ULONG): Integer; stdcall;
  external 'bcrypt.dll';
function BCryptDestroyKey(hKey: THandle): Integer; stdcall; external 'bcrypt.dll';
function BCryptEncrypt(hKey: THandle; pbInput: PByte; cbInput: ULONG; pPaddingInfo: Pointer;
  pbIV: PByte; cbIV: ULONG; pbOutput: PByte; cbOutput: ULONG; out pcbResult: ULONG;
  dwFlags: ULONG): Integer; stdcall; external 'bcrypt.dll';
function BCryptDecrypt(hKey: THandle; pbInput: PByte; cbInput: ULONG; pPaddingInfo: Pointer;
  pbIV: PByte; cbIV: ULONG; pbOutput: PByte; cbOutput: ULONG; out pcbResult: ULONG;
  dwFlags: ULONG): Integer; stdcall; external 'bcrypt.dll';

procedure CheckCNG(const AStatus: Integer; const AStep: string);
begin
  if AStatus < 0 then
    raise EEFCryptoError.CreateFmt(_('Encryption of the data: %s failed (%.8x).'), [AStep, AStatus]);
end;

// Encrypts (AEncrypt) or decrypts AInput. Encrypting fills ATag, decrypting
// checks it.
function CNGAesGcm(const AEncrypt: Boolean; const AKey, ANonce, AInput: TBytes;
  var ATag: TBytes): TBytes;
const
  GCM_MODE: PWideChar = 'ChainingModeGCM';
var
  LAlg, LKey: THandle;
  LInfo: TBCryptAuthInfo;
  LWritten: ULONG;
  LIn, LOut: PByte;
begin
  LAlg := 0;
  LKey := 0;
  SetLength(Result, Length(AInput));
  try
    CheckCNG(BCryptOpenAlgorithmProvider(LAlg, 'AES', nil, 0), 'AES');
    CheckCNG(BCryptSetProperty(LAlg, 'ChainingMode', PByte(GCM_MODE),
      (Length(string(GCM_MODE)) + 1) * SizeOf(WideChar), 0), 'GCM');
    CheckCNG(BCryptGenerateSymmetricKey(LAlg, LKey, nil, 0, @AKey[0], Length(AKey), 0), 'key');
    FillChar(LInfo, SizeOf(LInfo), 0);
    LInfo.cbSize := SizeOf(LInfo);
    LInfo.dwInfoVersion := 1;
    LInfo.pbNonce := @ANonce[0];
    LInfo.cbNonce := Length(ANonce);
    LInfo.pbTag := @ATag[0];
    LInfo.cbTag := Length(ATag);
    LIn := nil;
    LOut := nil;
    if Length(AInput) > 0 then
    begin
      LIn := @AInput[0];
      LOut := @Result[0];
    end;
    if AEncrypt then
      CheckCNG(BCryptEncrypt(LKey, LIn, Length(AInput), @LInfo, nil, 0, LOut, Length(Result),
        LWritten, 0), 'encrypt')
    else if BCryptDecrypt(LKey, LIn, Length(AInput), @LInfo, nil, 0, LOut, Length(Result),
      LWritten, 0) < 0 then
      raise EEFCryptoError.Create(_('The encrypted value is not valid: altered, or encrypted with another key.'));
  finally
    if LKey <> 0 then
      BCryptDestroyKey(LKey);
    if LAlg <> 0 then
      BCryptCloseAlgorithmProvider(LAlg, 0);
  end;
end;

{$ENDIF}

{ OpenSSL }

type
  TEVP_CIPHER_CTX_new = function: Pointer; cdecl;
  TEVP_CIPHER_CTX_free = procedure(ACtx: Pointer); cdecl;
  TEVP_aes_256_gcm = function: Pointer; cdecl;
  TEVP_CipherInit_ex = function(ACtx, ACipher, AEngine: Pointer; AKey, AIV: PByte;
    AEnc: Integer): Integer; cdecl;
  TEVP_CIPHER_CTX_ctrl = function(ACtx: Pointer; AType, AArg: Integer; APtr: Pointer): Integer; cdecl;
  TEVP_CipherUpdate = function(ACtx: Pointer; AOut: PByte; var AOutLen: Integer; AIn: PByte;
    AInLen: Integer): Integer; cdecl;
  TEVP_CipherFinal_ex = function(ACtx: Pointer; AOut: PByte; var AOutLen: Integer): Integer; cdecl;

const
  EVP_CTRL_GCM_SET_IVLEN = $9;
  EVP_CTRL_GCM_GET_TAG = $10;
  EVP_CTRL_GCM_SET_TAG = $11;
  {$IFDEF MSWINDOWS}
  {$IFDEF WIN64}
  OPENSSL_LIBRARIES: array[0..2] of string = ('libcrypto-3-x64.dll', 'libcrypto-1_1-x64.dll', 'libeay32.dll');
  {$ELSE}
  OPENSSL_LIBRARIES: array[0..2] of string = ('libcrypto-3.dll', 'libcrypto-1_1.dll', 'libeay32.dll');
  {$ENDIF}
  {$ELSE}
  OPENSSL_LIBRARIES: array[0..3] of string = ('libcrypto.so.3', 'libcrypto.so.1.1', 'libcrypto.so.1.0.0', 'libcrypto.so');
  {$ENDIF}

var
  GOpenSSLLock: TCriticalSection;
  GOpenSSLTried: Boolean;
  GOpenSSLLoaded: Boolean;
  EVP_CIPHER_CTX_new: TEVP_CIPHER_CTX_new;
  EVP_CIPHER_CTX_free: TEVP_CIPHER_CTX_free;
  EVP_aes_256_gcm: TEVP_aes_256_gcm;
  EVP_CipherInit_ex: TEVP_CipherInit_ex;
  EVP_CIPHER_CTX_ctrl: TEVP_CIPHER_CTX_ctrl;
  EVP_CipherUpdate: TEVP_CipherUpdate;
  EVP_CipherFinal_ex: TEVP_CipherFinal_ex;

function LoadOpenSSL: Boolean;
var
  LLibrary: HMODULE;
  LName: string;

  function Bind(const AName: string): Pointer;
  begin
    Result := GetProcAddress(LLibrary, PChar(AName));
  end;

begin
  GOpenSSLLock.Enter;
  try
    if not GOpenSSLTried then
    begin
      GOpenSSLTried := True;
      LLibrary := 0;
      for LName in OPENSSL_LIBRARIES do
      begin
        LLibrary := SafeLoadLibrary(LName);
        if LLibrary <> 0 then
          Break;
      end;
      if LLibrary <> 0 then
      begin
        @EVP_CIPHER_CTX_new := Bind('EVP_CIPHER_CTX_new');
        @EVP_CIPHER_CTX_free := Bind('EVP_CIPHER_CTX_free');
        @EVP_aes_256_gcm := Bind('EVP_aes_256_gcm');
        @EVP_CipherInit_ex := Bind('EVP_CipherInit_ex');
        @EVP_CIPHER_CTX_ctrl := Bind('EVP_CIPHER_CTX_ctrl');
        @EVP_CipherUpdate := Bind('EVP_CipherUpdate');
        @EVP_CipherFinal_ex := Bind('EVP_CipherFinal_ex');
        GOpenSSLLoaded := Assigned(EVP_CIPHER_CTX_new) and Assigned(EVP_CIPHER_CTX_free)
          and Assigned(EVP_aes_256_gcm) and Assigned(EVP_CipherInit_ex)
          and Assigned(EVP_CIPHER_CTX_ctrl) and Assigned(EVP_CipherUpdate)
          and Assigned(EVP_CipherFinal_ex);
      end;
    end;
    Result := GOpenSSLLoaded;
  finally
    GOpenSSLLock.Leave;
  end;
end;

function IsOpenSSLAvailable: Boolean;
begin
  Result := LoadOpenSSL;
end;

procedure CheckOpenSSL(const AResult: Integer; const AStep: string);
begin
  if AResult <= 0 then
    raise EEFCryptoError.CreateFmt(_('Encryption of the data: %s failed (OpenSSL).'), [AStep]);
end;

function OpenSSLAesGcm(const AEncrypt: Boolean; const AKey, ANonce, AInput: TBytes;
  var ATag: TBytes): TBytes;
var
  LCtx: Pointer;
  LEnc, LLen, LFinal: Integer;
  LDummy: Byte;
  LIn, LOut: PByte;
begin
  if not LoadOpenSSL then
    raise EEFCryptoError.Create(_('Encryption of the data needs OpenSSL (libcrypto), which could not be loaded.'));
  LEnc := Ord(AEncrypt);
  SetLength(Result, Length(AInput));
  LCtx := EVP_CIPHER_CTX_new();
  if LCtx = nil then
    raise EEFCryptoError.Create(_('Encryption of the data: no OpenSSL context.'));
  try
    CheckOpenSSL(EVP_CipherInit_ex(LCtx, EVP_aes_256_gcm(), nil, nil, nil, LEnc), 'AES-GCM');
    CheckOpenSSL(EVP_CIPHER_CTX_ctrl(LCtx, EVP_CTRL_GCM_SET_IVLEN, Length(ANonce), nil), 'nonce');
    CheckOpenSSL(EVP_CipherInit_ex(LCtx, nil, nil, @AKey[0], @ANonce[0], LEnc), 'key');
    if not AEncrypt then
      CheckOpenSSL(EVP_CIPHER_CTX_ctrl(LCtx, EVP_CTRL_GCM_SET_TAG, Length(ATag), @ATag[0]), 'tag');
    if Length(AInput) > 0 then
    begin
      LIn := @AInput[0];
      LOut := @Result[0];
    end
    else
    begin
      LIn := @LDummy;
      LOut := @LDummy;
    end;
    LLen := 0;
    CheckOpenSSL(EVP_CipherUpdate(LCtx, LOut, LLen, LIn, Length(AInput)), 'update');
    LFinal := 0;
    if EVP_CipherFinal_ex(LCtx, @LDummy, LFinal) <= 0 then
    begin
      if AEncrypt then
        CheckOpenSSL(0, 'final');
      raise EEFCryptoError.Create(_('The encrypted value is not valid: altered, or encrypted with another key.'));
    end;
    if AEncrypt then
      CheckOpenSSL(EVP_CIPHER_CTX_ctrl(LCtx, EVP_CTRL_GCM_GET_TAG, Length(ATag), @ATag[0]), 'tag');
  finally
    EVP_CIPHER_CTX_free(LCtx);
  end;
end;

function AesGcm(const AEncrypt: Boolean; const AKey, ANonce, AInput: TBytes;
  var ATag: TBytes): TBytes;
begin
  Assert(Length(AKey) = EF_DATA_KEY_LENGTH, 'A data key is 32 bytes, not ' + IntToStr(Length(AKey)));
  {$IFDEF MSWINDOWS}
  if EFCryptoBackend = cbPlatform then
    Exit(CNGAesGcm(AEncrypt, AKey, ANonce, AInput, ATag));
  {$ENDIF}
  Result := OpenSSLAesGcm(AEncrypt, AKey, ANonce, AInput, ATag);
end;

function EncryptData(const AText: string; const AKey: TBytes): string;
var
  LNonce, LTag, LCipher: TBytes;
begin
  if Length(AKey) <> EF_DATA_KEY_LENGTH then
    raise EEFCryptoError.CreateFmt(_('The data key is not valid: it must be %d bytes in base64.'),
      [EF_DATA_KEY_LENGTH]);
  LNonce := RandomBytes(NONCE_LENGTH);
  SetLength(LTag, TAG_LENGTH);
  LCipher := AesGcm(True, AKey, LNonce, TEncoding.UTF8.GetBytes(AText), LTag);
  Result := EF_ENCRYPTED_DATA_PREFIX +
    TNetEncoding.Base64.EncodeBytesToString(LNonce + LTag + LCipher).Replace(#13, '').Replace(#10, '');
end;

function DecryptData(const AData: string; const AKey: TBytes): string;
var
  LAll, LNonce, LTag, LCipher: TBytes;
begin
  if Length(AKey) <> EF_DATA_KEY_LENGTH then
    raise EEFCryptoError.CreateFmt(_('The data key is not valid: it must be %d bytes in base64.'),
      [EF_DATA_KEY_LENGTH]);
  if not IsEncryptedData(AData) then
    raise EEFCryptoError.Create(_('The value is not encrypted.'));
  try
    LAll := TNetEncoding.Base64.DecodeStringToBytes(Copy(AData, Length(EF_ENCRYPTED_DATA_PREFIX) + 1, MaxInt));
  except
    SetLength(LAll, 0);
  end;
  if Length(LAll) < NONCE_LENGTH + TAG_LENGTH then
    raise EEFCryptoError.Create(_('The encrypted value is not valid: altered, or encrypted with another key.'));
  LNonce := Copy(LAll, 0, NONCE_LENGTH);
  LTag := Copy(LAll, NONCE_LENGTH, TAG_LENGTH);
  LCipher := Copy(LAll, NONCE_LENGTH + TAG_LENGTH, MaxInt);
  Result := TEncoding.UTF8.GetString(AesGcm(False, AKey, LNonce, LCipher, LTag));
end;

initialization
  GOpenSSLLock := TCriticalSection.Create;

finalization
  FreeAndNil(GOpenSSLLock);

end.
