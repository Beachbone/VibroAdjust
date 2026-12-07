unit userial;
// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 JaKSo – siehe LICENSE

{$mode objfpc}{$H+}

// Serieller Treiber (Synapse TBlockSerial, 9600 8N1).
//
// Protokoll – ermittelt per Proxy-Mitschnitt (2026-07-01) und per Ghidra-Analyse
// von BILZ.exe (2026-10-18, Details in BILZ_EXE_ANALYSE.md):
//
//   '0' (0x30)  SendParams : TX 0x30 allein -> RX Echo 0x30 -> TX 27 Byte
//                            Parameterpaket, EINZELN (je ein Write) -> RX ACK 0x30
//   '1' (0x31)  SendReset  : TX 1000× 0x31
//   '2' (0x32)  ReadParams : TX 1 Byte, RX 27 Byte Parameterpaket
//   '3' (0x33)  ReadLive   : TX 1 Byte, RX 13 Byte Live-Werte (Ist/Soll je Kanal)
//   Status      PollStatus : nichts senden, anstehende Bytes lesen; erstes Byte
//                            <> 0 = Fehlercode der Steuerung (siehe BilzStatusText)
//
// Paketformat (27 Byte Lesen / 28 Byte Senden, Senden = 0x30 + Paket):
//   [Header 6 Byte][Kp 3x2 Byte][Tn 3x2 Byte][Sollwert 3x2 Byte][Trailer 3 Byte]
//   - Werte 2 Byte Little-Endian, Kanalreihenfolge 1/2/3
//   - Kp:  raw = Kp * 256                  (Q8-Festkomma)
//   - Tn:  raw = 256 / Tn                  (Kehrwert! Q8-Festkomma)
//   - Sollwert: raw = direkte Digits, keine Skalierung
//   - Header 0 = Ditherfrequenz, 1..2 = Ditherstrom (16 Bit LE, 2 × mA),
//     3 = Rampensteigung, 4 = Rampenvorabschaltung, 5 = konstant 0x0A
//   - Ist ein Kanalparameter auf JUMPER/POTI (statt EEPROM) gestellt, sendet
//     die Software 0 als Platzhalter für diesen Kanal (Hardware ignoriert es).
//   - Trailer 0 = Fenster; Trailer 1 und 2 = beim letzten Lesen empfangene
//     Bytes, beim Senden mit $3F bzw. $0F ODER-verknüpft zurückgespielt
//     (untere Bits = Quelle EEPROM/Jumper je Parameter, obere = Gerätezustand)
//
// Live-Paket (13 Byte): [Ist K1][Ist K2][Ist K3][Soll K1][Soll K2][Soll K3][0x7F]
//
// Noch unbekannt:
//   - Bedeutung der oberen Bits in Trailer 1 und 2 (werden unverändert zurückgespielt)
//   - Status-Byte 7 (vermutlich Entlüftungstaste)

interface

uses
  SysUtils, DateUtils, Classes, Math, Windows, Registry, synaser, ucontroller;

const
  BILZ_CMD_SEND  = $30;  // '0' – Parameter senden
  BILZ_CMD_RESET = $31;  // '1' – Reset (×1000)
  BILZ_CMD_READ  = $32;  // '2' – Parameter lesen (einmalig)
  BILZ_CMD_LIVE  = $33;  // '3' – Live-Werte lesen (wiederholt)

  BILZ_RESET_COUNT = 1000;
  BILZ_ACK_TIMEOUT  = 2000;  // ms – Wartezeit auf ACK nach Sende-Befehl (immer <200ms beobachtet, aber altes Steuergerät – grosszuegig bemessen)
  BILZ_READ_TIMEOUT = 2000;  // ms – Wartezeit auf Antwort nach Leseanforderung
  // Mindestabstand zwischen zwei Sende-Retries bei PollSend – Steuerung aus
  // den 1990ern, kein modernes Tempo annehmen. Nicht im Sekundentakt senden.
  BILZ_RETRY_COOLDOWN_MS = 3000;

  BILZ_PARAMS_LEN = 27;  // Antwortlänge ReadParams (0x32)
  BILZ_LIVE_LEN   = 13;  // Antwortlänge ReadLive   (0x33)
  BILZ_SEND_LEN   = 28;  // Sendelänge SendParams   (0x30 + Payload)
  BILZ_HEADER_LEN = 6;

  // Wie BILZ.exe: Ist beim Status-Poll vor dem Senden ein Fehlercode (1..7)
  // da, wird NICHT gesendet (das Original meldet den Fehler und resettet).
  // Auf False setzen, um trotz gemeldetem Fehler zu senden.
  BILZ_BLOCK_ON_FAULT = True;

  // Diagnose-Log bilz_debug.log (Rohbytes, Ablauf von ACK/Senden). Aus; zum Eingrenzen
  // von Protokollproblemen auf True setzen.
  BILZ_DEBUG_LOG = False;

type
  // Ergebnis eines einzelnen, nicht-blockierenden PollSend-Aufrufs.
  TSendPollResult = (sprWaiting, sprSuccess, sprSendError);

  // 27-Byte-Parameterblock (Lese-Antwort, Sende-Nutzlast, .blz/.dat-Datei).
  TBilzBlock = array[0..BILZ_PARAMS_LEN - 1] of Byte;

  // Ergebnis der Sende-Sequenz 0x30 -> Echo -> 27 Einzelbytes -> ACK.
  TTransmitResult = (trOk, trNoEcho, trNoAck, trSendError);

  TBilzSerial = class
  private
    FSerial:      TBlockSerial;
    FConnected:   Boolean;
    FPort:        string;
    FLastError:   string;
    FHeaderRaw:   array[0..BILZ_HEADER_LEN - 1] of Byte;
    FHeaderValid: Boolean;
    FTrailerRaw:  array[0..1] of Byte;  // Trailer 1/2 vom letzten ReadParams
    FLastStatus:  Byte;                 // letzter Fehlercode aus PollStatus

    FPendingBuf:     array[0..BILZ_SEND_LEN - 1] of Byte;
    FPendingActive:   Boolean;
    FLastSent:        array[0..BILZ_SEND_LEN - 1] of Byte;   // zuletzt erfolgreich gesendetes Paket
    FLastSentValid:   Boolean;
    FDeviceBusy:      Boolean;                               // Steuerung läuft gerade an: Parameter in der Antwort sind noch nicht gültig
    FLastFault:       Byte;                                  // Statusbyte 1..7 aus der letzten Antwort (0 = keine Störung)
    FLastLiveHex:     string;                                // zuletzt protokollierte Live-Rohbytes (nur Änderungen loggen)
    FLastRead:        TBilzBlock;                          // zuletzt gelesener Parameterblock
    FPendingStart:    TDateTime;
    FPendingLastTry:  TDateTime;

    function SendByte(B: Byte): Boolean;
    function WaitForAck(TimeoutMs: Integer): Boolean;
    procedure BuildSendBuffer(ACtrl: TControllerUnit; out ABuf: array of Byte);
    function  TransmitPacket(const ABuf: array of Byte): TTransmitResult;
    function  CheckFaultBeforeSend: Boolean;
    procedure DrainStrayBytes(QuietMs, MaxTotalMs: Integer);
    procedure DebugLog(const S: string);  // schreibt nur bei BILZ_DEBUG_LOG = True
    function  HexDump(const ABuf: array of Byte; ACount: Integer): string;
    function  CheckFaultReply(const ABuf: array of Byte; ACount: Integer; ACtrl: TControllerUnit): Boolean;
    function  CompareBuf(const ASent: array of Byte): string;
  public
    constructor Create;
    destructor  Destroy; override;

    function  Connect(const APort: string): Boolean;
    procedure Disconnect;

    // Reset: sendet '1' (0x31) exakt 1000-mal
    function SendReset: Boolean;

    // Status-Poll wie in BILZ.exe: sendet nichts, liest alles was anliegt und
    // liefert das ERSTE Byte (0 = nichts da / kein Fehler). Verwirft den Rest.
    // Fehlercodes: siehe BilzStatusText.
    function PollStatus: Byte;

    // Parameter lesen ('2'): füllt Kp/Tn/Sollwert je Kanal und Rampenvorab-
    // schaltung in ACtrl. Muss vor dem ersten SendParams aufgerufen werden
    // (Header wird sonst nicht bekannt und SendParams schlägt fehl).
    function ReadParams(ACtrl: TControllerUnit): Boolean;

    // Live-Werte lesen ('3'): füllt Ist-Wert je Kanal in ACtrl.
    function ReadLive(ACtrl: TControllerUnit): Boolean;

    // Parameter senden ('0'), BLOCKIEREND: sendet sofort, wartet synchron auf
    // ACK (bis BILZ_ACK_TIMEOUT). Kann bei "beschäftigter" Steuerung ohne
    // Rückmeldung fehlschlagen (kein automatischer Retry). Für UI-Code
    // stattdessen PrepareSend + PollSend (nicht-blockierend, mit Retry).
    function SendParams(ACtrl: TControllerUnit): Boolean;

    // Nicht-blockierender Sendeweg mit automatischem Retry: PrepareSend baut
    // das Paket und merkt es vor (kein Warten, keine Übertragung). PollSend
    // sendet bei jedem Aufruf sofort und wartet kurz auf ACK – aus einem
    // Timer-Tick heraus wiederholt aufrufen, bis sprSuccess/sprSendError
    // zurückkommt (sprWaiting = Steuerung beschäftigt, nächster Tick versucht
    // erneut). CancelSend bricht das Warten ab.
    function  PrepareSend(ACtrl: TControllerUnit): Boolean;
    function  PollSend: TSendPollResult;
    procedure CancelSend;
    function  PendingElapsedSec: Integer;

    property Connected:     Boolean read FConnected;
    property Port:          string  read FPort;
    property DeviceBusy:    Boolean read FDeviceBusy;  // True = Steuerung im Anlauf (Statusbyte != $7F), Parameter nicht übernommen
    property LastFault:     Byte    read FLastFault;   // Störungscode 1..7 der letzten Antwort, sonst 0
    property LastError:     string  read FLastError;
    property SendPending:   Boolean read FPendingActive;
    // Vergleicht den zuletzt gelesenen Block mit dem zuletzt gesendeten Paket.
    // '' = alles angekommen, sonst Beschreibung der Abweichungen.
    function  VerifyReadBack: string;
    function  DiffersFromDevice(ACtrl: TControllerUnit): Boolean;
    property LastStatus:    Byte    read FLastStatus;
    // Trailer 1/2 vom letzten ReadParams (vor dem ersten Lesen $3F/$7F).
    procedure LogNote(const S: string);  // schreibt in bilz_debug.log
    function  Trailer1: Byte;
    function  Trailer2: Byte;
  end;

procedure GetAvailablePorts(AList: TStrings);

// Adapter-Name zu einem COM-Port (z. B. 'COM3' -> 'USB Serial Port'), aus dem
// Geräte-Manager (Registry). '' wenn unbekannt. RefreshPortDescriptions liest neu ein
// (nach dem Einstecken eines USB-Adapters).
function  GetPortDescription(const APort: string): string;
procedure RefreshPortDescriptions;

// Fehlertext zu einem Status-Byte (Tabelle aus BILZ.exe, FUN_00402b00).
function BilzStatusText(AStatus: Byte): string;

// .blz/.dat-Dateien des Originals: roher 27-Byte-Parameterblock ohne Kopf.
// Beide Funktionen liefern '' bei Erfolg, sonst eine Fehlermeldung.
// Beim Laden bleiben Werte mit Rohwert 0 (JUMPER/POTI) unverändert; die
// Trailer-Bytes der Datei werden ignoriert (Gerätezustand einer anderen Anlage).
function SaveBlzFile(const AFileName: string; ACtrl: TControllerUnit;
  ATrailer1, ATrailer2: Byte): string;
function LoadBlzFile(const AFileName: string; ACtrl: TControllerUnit): string;

implementation

// ── Wert-Konvertierung ────────────────────────────────────────────────────────

function KpToRaw(AKp: Double): Word;
begin
  Result := Word(Round(EnsureRange(AKp, 0.01, 19.99) * 256));
end;

function RawToKp(ARaw: Word): Double;
begin
  if ARaw = 0 then Result := 0.01  // JUMPER/POTI-Platzhalter, kein echter Wert
  else Result := ARaw / 256;
end;

function TnToRaw(ATn: Double): Word;
begin
  Result := Word(Round(256 / EnsureRange(ATn, 0.01, 19.99)));
end;

function RawToTn(ARaw: Word): Double;
begin
  if ARaw = 0 then Result := 19.99  // JUMPER/POTI-Platzhalter, kein echter Wert
  else Result := 256 / ARaw;
end;

// Ditherfrequenz: raw = 6 − Index in DITHER_FREQS
function FreqToRaw(AFreq: Integer): Byte;
var
  I: Integer;
begin
  Result := 3;  // Fallback: Index von 43 Hz
  for I := 0 to High(DITHER_FREQS) do
    if DITHER_FREQS[I] = AFreq then
    begin
      Result := Byte(6 - I);
      Exit;
    end;
end;

// Ditherstrom: raw = 2 × mA als 16-Bit Little-Endian in Header-Pos. 1 (Low)
// und 2 (High), 0..500 mA. Kein "mod 256": ab 128 mA wäre der Wert falsch.
function DitherStromToRaw(AmA: Integer): Word;
begin
  Result := Word(2 * EnsureRange(AmA, 0, 500));
end;

function RawToDitherStrom(ARaw: Word): Integer;
begin
  Result := ARaw div 2;
end;

function BilzStatusText(AStatus: Byte): string;
begin
  case AStatus of
    0: Result := 'kein Fehler';
    1: Result := 'Kurzschluss an einem Proportionalventil';
    2: Result := 'Kabelbruch Kanal 1';
    3: Result := 'Kabelbruch Kanal 2';
    4: Result := 'Kabelbruch Kanal 3';
    5: Result := 'Speisespannung unter 21V';
    6: Result := 'Netzdruck zu niedrig';
    7: Result := 'Taste ENTLÜFTEN gedrückt';
  else
    Result := 'Allgemeiner Fehler';
  end;
end;

// Rampensteigung: raw = round(1024 / sec).
// raw=0 bedeutet laut Handbuch "Rampenfahrt AUS" – nicht mit 255 verwechseln (das wäre eine
// sehr schnelle ~4-s-Rampe). Bei Rampenfahrt EIN sind Kp/Tn deaktiviert: Wird fälschlich 255
// statt 0 gesendet, bleibt die Steuerung im Rampenmodus und regelt nicht.
function RampSteigToRaw(ASec: Integer): Byte;
begin
  if ASec <= 0 then Result := 0
  else Result := Byte(EnsureRange(Round(1024 / ASec), 1, 255));
end;

function RawToRampSteig(ARaw: Byte): Integer;
begin
  if ARaw = 0 then Result := 0  // Rampenfahrt AUS
  else Result := Round(1024 / ARaw);
end;

// ── Parameterblock (27 Byte) ──────────────────────────────────────────────────
// Derselbe Block steckt in der Lese-Antwort (0x32), in der Sende-Nutzlast (0x30)
// und in den .blz/.dat-Dateien des Originals.

procedure ParamsToBlock(ACtrl: TControllerUnit; ATrailer1, ATrailer2: Byte;
  out ABlk: TBilzBlock);
var
  I:   Integer;
  Raw: Word;
begin
  FillChar(ABlk, SizeOf(ABlk), 0);
  ABlk[0] := FreqToRaw(ACtrl.Globals.DitherFreq);          // Pos. 0 = Ditherfrequenz
  Raw := DitherStromToRaw(ACtrl.Globals.DitherStrom);
  ABlk[1] := Lo(Raw);                                      // Pos. 1 = Ditherstrom Low
  ABlk[2] := Hi(Raw);                                      // Pos. 2 = Ditherstrom High
  // Pos. 3 = Rampensteigung; bei Rampenfahrt AUS immer 0 (BILZ.exe: 0 wenn "EIN"
  // nicht gewählt). Das Eingabefeld erlaubt nur 4..300, ohne diese Abfrage ginge
  // nach dem Lesen einer Anlage mit Rampe AUS beim Senden die Rampe AN.
  if ACtrl.Globals.RampFahrt then
    ABlk[3] := RampSteigToRaw(ACtrl.Globals.RampSteig)
  else
    ABlk[3] := 0;
  ABlk[4] := Byte(EnsureRange(ACtrl.Globals.RampVorab, 0, 255));  // Pos. 4 = Rampenvorab
  ABlk[5] := $0A;                                          // Pos. 5 = konstant 0x0A

  for I := 0 to 2 do
  begin
    if ACtrl.Channels[I].KpSrc = psEEPROM then
      Raw := KpToRaw(ACtrl.Channels[I].Kp)
    else
      Raw := 0;
    ABlk[6 + I*2] := Lo(Raw); ABlk[7 + I*2] := Hi(Raw);

    if ACtrl.Channels[I].TnSrc = psEEPROM then
      Raw := TnToRaw(ACtrl.Channels[I].Tn)
    else
      Raw := 0;
    ABlk[12 + I*2] := Lo(Raw); ABlk[13 + I*2] := Hi(Raw);

    if ACtrl.Channels[I].SollSrc = psEEPROM then
      // Rohwert 0 bedeutet für die Steuerung „Sollwert vom Potentiometer" – bei Quelle EEPROM
      // deshalb nie 0 senden (Hardwarebereich 10..990)
      Raw := Word(EnsureRange(ACtrl.Channels[I].Soll, 10, 990))
    else
      Raw := 0;
    ABlk[18 + I*2] := Lo(Raw); ABlk[19 + I*2] := Hi(Raw);
  end;

  // Pos. 24 = Fenstergröße, direkte Digits.
  // Pos. 25/26: wie BILZ.exe die zuletzt gelesenen Bytes, ODER-verknüpft mit
  // $3F bzw. $0F (untere Bits = Quelle EEPROM, obere = Gerätezustand).
  ABlk[24] := Byte(EnsureRange(ACtrl.Globals.Fenster, 0, 255));
  ABlk[25] := ATrailer1 or $3F;
  ABlk[26] := ATrailer2 or $0F;
end;

function SrcFromBit(AByte, AMask: Byte): TParamSource;
begin
  if (AByte and AMask) <> 0 then Result := psEEPROM else Result := psJumperPoti;
end;

// AKeepIfZero: Kp/Tn/Soll mit Rohwert 0 (JUMPER/POTI-Platzhalter) lassen den
// bisherigen Wert des Kanals stehen (für Dateien); beim Lesen vom Gerät wird
// der Platzhalterwert übernommen wie bisher. Rückgabe False = unbekannter
// Frequenz-Code (die übrigen Felder sind trotzdem übernommen).
function BlockToParams(const ABlk: TBilzBlock; ACtrl: TControllerUnit;
  AKeepIfZero: Boolean): Boolean;
var
  I, FreqIdx: Integer;
  Raw: Word;
begin
  // Ditherfrequenz: Pos. 0 = 6 − Index in DITHER_FREQS (belegt durch die
  // Sprungtabelle in BILZ.exe, 0x403f44).
  FreqIdx := 6 - ABlk[0];
  Result := (FreqIdx >= 0) and (FreqIdx <= High(DITHER_FREQS));
  if Result then
    ACtrl.Globals.DitherFreq := DITHER_FREQS[FreqIdx];

  ACtrl.Globals.DitherStrom :=
    RawToDitherStrom(Word(ABlk[1]) or (Word(ABlk[2]) shl 8));
  ACtrl.Globals.RampSteig := RawToRampSteig(ABlk[3]);  // round(1024/sec)
  ACtrl.Globals.RampFahrt := ABlk[3] <> 0;  // raw 0 = Rampenfahrt AUS
  ACtrl.Globals.RampVorab := ABlk[4];
  ACtrl.Globals.Fenster   := ABlk[24];

  // Quelle je Parameter (EEPROM oder JUMPER/POTI):
  //  - vom Gerät: Trailer-Bits (Byte 25: Kp1-3 = Bit 0-2, Tn1-3 = Bit 3-5;
  //    Byte 26: Soll1-3 = Bit 0-2), gesetzt = EEPROM (aus BILZ.exe, FUN_00402c20)
  //  - aus Datei: die Dateien tragen immer 3F/7F, die Quelle steckt im Wert:
  //    Rohwert 0 = JUMPER/POTI (BILZ.exe sendet dafür 0)
  for I := 0 to 2 do
  begin
    Raw := ABlk[6 + I*2] or (ABlk[7 + I*2] shl 8);
    if AKeepIfZero then
    begin
      if Raw = 0 then ACtrl.Channels[I].KpSrc := psJumperPoti
      else begin ACtrl.Channels[I].KpSrc := psEEPROM; ACtrl.Channels[I].Kp := RawToKp(Raw); end;
    end
    else
    begin
      ACtrl.Channels[I].Kp := RawToKp(Raw);
      ACtrl.Channels[I].KpSrc := SrcFromBit(ABlk[25], 1 shl I);
    end;

    Raw := ABlk[12 + I*2] or (ABlk[13 + I*2] shl 8);
    if AKeepIfZero then
    begin
      if Raw = 0 then ACtrl.Channels[I].TnSrc := psJumperPoti
      else begin ACtrl.Channels[I].TnSrc := psEEPROM; ACtrl.Channels[I].Tn := RawToTn(Raw); end;
    end
    else
    begin
      ACtrl.Channels[I].Tn := RawToTn(Raw);
      ACtrl.Channels[I].TnSrc := SrcFromBit(ABlk[25], 1 shl (3 + I));
    end;

    Raw := ABlk[18 + I*2] or (ABlk[19 + I*2] shl 8);
    if AKeepIfZero then
    begin
      if Raw = 0 then ACtrl.Channels[I].SollSrc := psJumperPoti
      else begin ACtrl.Channels[I].SollSrc := psEEPROM; ACtrl.Channels[I].Soll := Raw; end;
    end
    else
    begin
      ACtrl.Channels[I].Soll := Raw;
      ACtrl.Channels[I].SollSrc := SrcFromBit(ABlk[26], 1 shl I);
    end;
  end;
end;

function SaveBlzFile(const AFileName: string; ACtrl: TControllerUnit;
  ATrailer1, ATrailer2: Byte): string;
var
  Blk: TBilzBlock;
  FS:  TFileStream;
begin
  Result := '';
  ParamsToBlock(ACtrl, ATrailer1, ATrailer2, Blk);
  try
    FS := TFileStream.Create(AFileName, fmCreate);
    try
      FS.WriteBuffer(Blk, SizeOf(Blk));
    finally
      FS.Free;
    end;
  except
    on E: Exception do Result := 'Speichern fehlgeschlagen: ' + E.Message;
  end;
end;

function LoadBlzFile(const AFileName: string; ACtrl: TControllerUnit): string;
var
  Blk: TBilzBlock;
  FS:  TFileStream;
begin
  Result := '';
  try
    FS := TFileStream.Create(AFileName, fmOpenRead or fmShareDenyWrite);
    try
      if FS.Size <> SizeOf(Blk) then
      begin
        Result := Format('Keine gültige Parameterdatei der Originalsoftware (%d statt %d Byte)',
          [FS.Size, SizeOf(Blk)]);
        Exit;
      end;
      FS.ReadBuffer(Blk, SizeOf(Blk));
    finally
      FS.Free;
    end;
  except
    on E: Exception do begin Result := 'Laden fehlgeschlagen: ' + E.Message; Exit; end;
  end;
  if not BlockToParams(Blk, ACtrl, True) then
    Result := Format('Ditherfrequenz-Code %d unbekannt – übrige Werte wurden geladen',
      [Blk[0]]);
end;

// ── Konstruktor/Destruktor ────────────────────────────────────────────────────

constructor TBilzSerial.Create;
begin
  inherited Create;
  FSerial      := TBlockSerial.Create;
  FConnected   := False;
  FHeaderValid := False;
  FLastError   := '';
  FTrailerRaw[0] := $3F;
  FTrailerRaw[1] := $7F;
end;

procedure TBilzSerial.LogNote(const S: string);
begin
  DebugLog(S);
end;

function TBilzSerial.Trailer1: Byte;
begin
  Result := FTrailerRaw[0];
end;

function TBilzSerial.Trailer2: Byte;
begin
  Result := FTrailerRaw[1];
end;

destructor TBilzSerial.Destroy;
begin
  Disconnect;
  FSerial.Free;
  inherited Destroy;
end;

// ── Verbindung ────────────────────────────────────────────────────────────────

function TBilzSerial.Connect(const APort: string): Boolean;
begin
  Result := False;
  FLastError   := '';
  FHeaderValid := False;
  // Ein noch offener Port (z. B. nach abgebrochenem Verbinden) würde sonst als
  // verwaistes Handle gesperrt bleiben.
  Disconnect;
  try
    FSerial.Connect(APort);
    FSerial.Config(9600, 8, 'N', SB1, False, False);
    Sleep(100);
    FSerial.Purge;
    if FSerial.LastError = 0 then
    begin
      FPort      := APort;
      FConnected := True;
      Result     := True;
    end
    else
    begin
      FLastError := Format('Verbindungsfehler (Code %d)', [FSerial.LastError]);
      FSerial.CloseSocket;
    end;
  except
    on E: Exception do
    begin
      FLastError := E.Message;
      FSerial.CloseSocket;  // Handle freigeben, auch wenn Config/Purge fehlschlug
    end;
  end;
end;

procedure TBilzSerial.Disconnect;
begin
  if FConnected then
  begin
    FSerial.CloseSocket;
    FConnected   := False;
    FPort        := '';
    FHeaderValid := False;
  end;
end;

// ── Interne Hilfsmethoden ─────────────────────────────────────────────────────

function TBilzSerial.SendByte(B: Byte): Boolean;
begin
  FSerial.SendByte(B);
  Result := FSerial.LastError = 0;
  if not Result then
    FLastError := Format('Sendefehler (Code %d)', [FSerial.LastError]);
end;

function TBilzSerial.WaitForAck(TimeoutMs: Integer): Boolean;
var
  B: Byte;
  Elapsed, StepMs: Integer;
const
  STEP_MS = 200;
begin
  // ACK = Echo des Befehlsbytes 0x30, kommt schnell (~100-150 ms). Nicht mit
  // RecvBufferEx(28 Byte) warten: blockiert 2 s pro Versuch und erkennt das schnelle ACK nie.
  // Danach folgt mit Verzögerung noch ein volles 28-Byte-Echo des Pakets – DrainStrayBytes
  // muss nach WaitForAck laufen, bevor der nächste Befehl gesendet wird.
  // Davor können Heartbeat-Bytes (0x04) ankommen: unpassende Bytes verwerfen und bis zum
  // Timeout weiter auf 0x30 warten.
  Result  := False;
  Elapsed := 0;
  while Elapsed < TimeoutMs do
  begin
    StepMs := STEP_MS;
    if StepMs > TimeoutMs - Elapsed then StepMs := TimeoutMs - Elapsed;
    B := FSerial.RecvByte(StepMs);
    if FSerial.LastError = 0 then
    begin
      if B = BILZ_CMD_SEND then
      begin
        Result := True;
        DebugLog('WaitForAck: OK ($30 erhalten)');
        Exit;
      end
      else
        DebugLog(Format('WaitForAck: Byte $%.2x verworfen, warte weiter', [B]));
    end;
    Inc(Elapsed, StepMs);
  end;
  FLastError := 'Timeout – kein ACK von Hardware';
  DebugLog('WaitForAck: TIMEOUT');
end;

// Diagnose-Log: schreibt in bilz_debug.log im Programmverzeichnis, solange BILZ_DEBUG_LOG gesetzt ist.
procedure TBilzSerial.DebugLog(const S: string);
var
  F: TextFile;
  FName: string;
begin
  if not BILZ_DEBUG_LOG then Exit;
  FName := ExtractFilePath(ParamStr(0)) + 'bilz_debug.log';
  AssignFile(F, FName);
  try
    if FileExists(FName) then Append(F) else Rewrite(F);
    WriteLn(F, FormatDateTime('hh:nn:ss.zzz', Now) + ' ' + S);
  finally
    CloseFile(F);
  end;
end;

// Im Störungszustand sendet die Steuerung statt der Antwort fortlaufend ihr Statusbyte
// (1..7, z. B. 06 06 06 … = Netzdruck zu niedrig). Das ist kein Messwert und kein
// Parameterblock – sonst entstehen Phantomwerte und ein falsches „OK".
// True = Störung erkannt (ACtrl bekommt den Fehlerzustand, FLastError den Text).
function TBilzSerial.CheckFaultReply(const ABuf: array of Byte; ACount: Integer;
  ACtrl: TControllerUnit): Boolean;
var
  I, K, Cnt, Best: Integer;
  Code: Byte;
  Cause: TFailureCause;
begin
  Result := False;
  FLastFault := 0;
  if ACount < 1 then Exit;
  // Das häufigste Byte entscheidet; ein einzelnes verfälschtes Byte (z. B. 0F 07 07 …)
  // darf eine Störungsmeldung nicht zu „gültigen Parametern" machen.
  Code := ABuf[0];
  Best := 0;
  for I := 1 to 7 do
  begin
    Cnt := 0;
    for K := 0 to ACount - 1 do
      if ABuf[K] = I then Inc(Cnt);
    if Cnt > Best then begin Best := Cnt; Code := I; end;
  end;
  if (ACount < 8) or (Best < ACount - 2) then Exit;   // höchstens 2 abweichende Bytes tolerieren
  case Code of
    1: Cause := fcKurzschluss;
    2: Cause := fcKabelbruch1;
    3: Cause := fcKabelbruch2;
    4: Cause := fcKabelbruch3;
    5: Cause := fcSpeisespannung;
    6: Cause := fcNetzdruck;
  else Cause := fcEntlueftet;
  end;
  FLastFault := Code;
  FLastError := 'Steuerung meldet Störung: ' + BilzStatusText(Code);
  ACtrl.CommOk := True;        // die Steuerung antwortet ja, nur eben mit der Störung
  ACtrl.SetFailure(Cause);
  Result := True;
end;

function TBilzSerial.HexDump(const ABuf: array of Byte; ACount: Integer): string;
var I: Integer;
begin
  Result := '';
  for I := 0 to Min(ACount, Length(ABuf)) - 1 do
    Result := Result + IntToHex(ABuf[I], 2) + ' ';
  Result := Trim(Result);
end;

// Liest und verwirft alle Bytes, die noch eintreffen, bis QuietMs am Stück
// nichts mehr kommt (oder MaxTotalMs insgesamt verstrichen sind). Nötig nach
// einem erfolgreichen ACK, weil die Steuerung offenbar noch ein verzögertes
// volles Echo des gesendeten Pakets hinterherschickt – ohne
// dieses Abwarten kollidiert der nächste Befehl (z. B. ReadParams) damit und
// liefert Datenmüll.
procedure TBilzSerial.DrainStrayBytes(QuietMs, MaxTotalMs: Integer);
var
  B: Byte;
  Start: TDateTime;
begin
  Start := Now;
  repeat
    B := FSerial.RecvByte(QuietMs);
    if FSerial.LastError <> 0 then Exit;  // QuietMs ohne weiteres Byte -> fertig
  until MilliSecondsBetween(Now, Start) >= MaxTotalMs;
end;

// ── Protokoll-Befehle ─────────────────────────────────────────────────────────

function TBilzSerial.SendReset: Boolean;
var
  Buf: array[0..BILZ_RESET_COUNT - 1] of Byte;
begin
  Result := False;
  if not FConnected then begin FLastError := 'Nicht verbunden'; Exit; end;

  FHeaderValid := False;  // Nach Reset gelten evtl. andere Werte – neu einlesen
  DebugLog(Format('%s Reset gesendet (%d x $31)', [FPort, BILZ_RESET_COUNT]));
  FillChar(Buf, SizeOf(Buf), BILZ_CMD_RESET);  // 1000× 0x31
  FSerial.SendBuffer(@Buf[0], BILZ_RESET_COUNT);
  Result := FSerial.LastError = 0;
  if not Result then
    FLastError := Format('Reset-Sendefehler (Code %d)', [FSerial.LastError]);
end;

function TBilzSerial.PollStatus: Byte;
var
  N, Got: Integer;
  Tmp: array[0..1023] of Byte;
begin
  Result := 0;
  if not FConnected then Exit;
  N := FSerial.WaitingData;
  if N <= 0 then Exit;
  if N > SizeOf(Tmp) then N := SizeOf(Tmp);
  Got := FSerial.RecvBufferEx(@Tmp[0], N, 100);
  if Got > 0 then
    Result := Tmp[0];
  DebugLog(Format('PollStatus: %d Byte gelesen, erstes $%.2x', [Got, Result]));
end;

// Status-Poll vor dem Senden (wie BILZ.exe). Liefert True, wenn gesendet werden
// darf. Werte außerhalb 1..7 (z. B. verspätete Echo-Bytes $30) gelten NICHT als
// Fehler – das Original würde sie als "Allgemeiner Fehler" melden, hier könnten
// es aber Reste eines früheren Zyklus sein.
function TBilzSerial.CheckFaultBeforeSend: Boolean;
var
  St: Byte;
begin
  Result := True;
  St := PollStatus;
  FLastStatus := 0;
  if (St >= 1) and (St <= 7) then
  begin
    FLastStatus := St;
    DebugLog(Format('Status vor dem Senden: $%.2x = %s', [St, BilzStatusText(St)]));
    if BILZ_BLOCK_ON_FAULT then
    begin
      FLastError := 'Steuerung meldet: ' + BilzStatusText(St) +
                    ' – Ursache beheben und Reset auslösen';
      Result := False;
    end;
  end;
end;

// Sende-Sequenz wie BILZ.exe: 0x30 allein, auf Echo 0x30 warten, dann die 27
// Paketbytes EINZELN senden (ein Write pro Byte, ohne Pause), dann auf ACK 0x30
// warten. Das Echo ist ein echter Handshake – die frühere feste 50-ms-Pause
// ersetzt ihn nur ungefähr.
function TBilzSerial.TransmitPacket(const ABuf: array of Byte): TTransmitResult;
var
  I: Integer;
begin
  Result := trSendError;
  if not SendByte(ABuf[0]) then Exit;
  if not WaitForAck(BILZ_ACK_TIMEOUT) then
  begin
    FLastError := 'Kein Echo auf Sendebefehl (Fehler bei Telegramm Beginn)';
    Result := trNoEcho;
    Exit;
  end;
  for I := 1 to High(ABuf) do
    if not SendByte(ABuf[I]) then Exit;
  if WaitForAck(BILZ_ACK_TIMEOUT) then
    Result := trOk
  else
  begin
    FLastError := 'Kein ACK nach Parameterpaket (Fehler in der Rückmeldung)';
    Result := trNoAck;
  end;
end;

function TBilzSerial.ReadParams(ACtrl: TControllerUnit): Boolean;
var
  Buf: array[0..BILZ_PARAMS_LEN - 1] of Byte;
  Got: Integer;
  Blk: TBilzBlock;
begin
  Result := False;
  if not FConnected then begin FLastError := 'Nicht verbunden'; Exit; end;

  // Siehe ReadLive – Empfangspuffer vor der Anfrage leeren, um Kollision mit
  // verspäteten Bytes eines früheren Zyklus zu vermeiden.
  FSerial.Purge;

  if not SendByte(BILZ_CMD_READ) then Exit;

  Got := FSerial.RecvBufferEx(@Buf[0], SizeOf(Buf), BILZ_READ_TIMEOUT);
  DebugLog(Format('%s ReadParams: %d/%d Byte: %s', [FPort, Got, SizeOf(Buf), HexDump(Buf, Got)]));
  if CheckFaultReply(Buf, Got, ACtrl) then Exit;
  if Got <> SizeOf(Buf) then
  begin
    FLastError := Format('Parameter-Antwort unvollständig (%d/%d Byte)', [Got, SizeOf(Buf)]);
    ACtrl.CommOk := False;
    Exit;
  end;

  // Beim Anlauf nach Reset/Entlüften meldet die Steuerung Platzhalterwerte (Tn = 1,00 auf allen Kanälen,
  // Statusbyte 26 = $0F/$6F statt $7F). Nach dem Anlauf stehen
  // wieder die echten Werte darin – ohne dass etwas gesendet wurde. Diese Werte dürfen weder angezeigt noch
  // beim nächsten Senden zurückgeschrieben werden, sonst steht Tn dauerhaft auf 1,00.
  FDeviceBusy := (Buf[26] and $70) <> $70;
  if FDeviceBusy then
  begin
    FLastError := Format('Steuerung läuft gerade an (Statusbyte $%.2x) – Werte noch nicht gültig', [Buf[26]]);
    ACtrl.CommOk := True;
    Exit;
  end;

  // Header zwischenspeichern (Rest unverändert für SendParams übernehmen).
  Move(Buf[0], FHeaderRaw[0], SizeOf(FHeaderRaw));
  FTrailerRaw[0] := Buf[25];  // Quellen-Bits Kp/Tn (+ Gerätezustand)
  FTrailerRaw[1] := Buf[26];  // Quellen-Bits Sollwert (+ Gerätezustand)
  FHeaderValid := True;

  Move(Buf[0], Blk[0], SizeOf(Blk));
  Move(Buf[0], FLastRead[0], SizeOf(FLastRead));
  BlockToParams(Blk, ACtrl, False);

  ACtrl.CommOk := True;
  Result := True;
end;

function TBilzSerial.CompareBuf(const ASent: array of Byte): string;
const
  KANAL: array[0..2] of string = ('K1', 'K2', 'K3');
var
  I, S, R: Integer;
  Msg: string;
  N: Integer;

  procedure Add(const AText: string);
  begin
    Inc(N);
    if N <= 4 then
    begin
      if Msg <> '' then Msg := Msg + '; ';
      Msg := Msg + AText;
    end;
  end;

begin
  Result := '';
  Msg := '';
  N := 0;
  // gesendetes Paket: Byte 0 = Befehl, ab Byte 1 der 27-Byte-Block (wie gelesen)
  if ASent[1] <> FLastRead[0] then
    Add(Format('Ditherfrequenz-Code gesendet %d, gelesen %d', [ASent[1], FLastRead[0]]));
  S := ASent[2] or (ASent[3] shl 8);
  R := FLastRead[1] or (FLastRead[2] shl 8);
  if Abs(S - R) > 1 then
    Add(Format('Ditherstrom gesendet %g mA, gelesen %g mA', [S / 2, R / 2]));
  if ASent[4] <> FLastRead[3] then
    Add(Format('Rampe gesendet %d, gelesen %d', [ASent[4], FLastRead[3]]));
  if ASent[5] <> FLastRead[4] then
    Add(Format('Rampen-Vorabschaltung gesendet %d, gelesen %d', [ASent[5], FLastRead[4]]));
  // Kp (Q8), Tn (Kehrwert), Sollwert: je 16 Bit; Rohwert 0 = JUMPER/POTI-Platzhalter -> nicht prüfbar
  for I := 0 to 2 do
  begin
    S := ASent[1 + 6 + I * 2] or (ASent[1 + 7 + I * 2] shl 8);
    R := FLastRead[6 + I * 2] or (FLastRead[7 + I * 2] shl 8);
    if (S <> 0) and (Abs(S - R) > 1) then
      Add(Format('Kp %s gesendet %.2f, gelesen %.2f', [KANAL[I], S / 256.0, R / 256.0]));
    S := ASent[1 + 12 + I * 2] or (ASent[1 + 13 + I * 2] shl 8);
    R := FLastRead[12 + I * 2] or (FLastRead[13 + I * 2] shl 8);
    if (S <> 0) and (R <> 0) and (Abs(256.0 / S - 256.0 / R) > 0.05) then
      Add(Format('Tn %s gesendet %.2f, gelesen %.2f', [KANAL[I], 256.0 / S, 256.0 / R]));
    S := ASent[1 + 18 + I * 2] or (ASent[1 + 19 + I * 2] shl 8);
    R := FLastRead[18 + I * 2] or (FLastRead[19 + I * 2] shl 8);
    if (S <> 0) and (S <> R) then
      Add(Format('Sollwert %s gesendet %d, gelesen %d', [KANAL[I], S, R]));
  end;
  if ASent[1 + 24] <> FLastRead[24] then
    Add(Format('Fenster gesendet %d, gelesen %d', [ASent[1 + 24], FLastRead[24]]));
  // Quellen-Bits (untere Bits der Trailer); obere Bits sind Gerätezustand
  if (ASent[1 + 25] and $3F) <> (FLastRead[25] and $3F) then
    Add('Quelle Kp/Tn (EEPROM/JUMPER) weicht ab');
  if (ASent[1 + 26] and $0F) <> (FLastRead[26] and $0F) then
    Add('Quelle Sollwert (EEPROM/POTI) weicht ab');
  if N > 4 then Msg := Msg + Format(' (+%d weitere)', [N - 4]);
  Result := Msg;
end;

function TBilzSerial.VerifyReadBack: string;
begin
  Result := '';
  if not FLastSentValid then Exit;
  Result := CompareBuf(FLastSent);
end;

// True, wenn die Werte in ACtrl (z. B. aus den Eingabefeldern) vom zuletzt gelesenen
// Gerätestand abweichen, also noch nicht übernommen sind.
function TBilzSerial.DiffersFromDevice(ACtrl: TControllerUnit): Boolean;
var
  Buf: array[0..BILZ_SEND_LEN - 1] of Byte;
begin
  Result := False;
  if not FHeaderValid then Exit;
  BuildSendBuffer(ACtrl, Buf);
  Result := CompareBuf(Buf) <> '';
end;

function TBilzSerial.ReadLive(ACtrl: TControllerUnit): Boolean;
var
  Buf: array[0..BILZ_LIVE_LEN - 1] of Byte;
  Got, I: Integer;
  HexLine: string;
begin
  Result := False;
  if not FConnected then begin FLastError := 'Nicht verbunden'; Exit; end;

  // Empfangspuffer vor der Anfrage leeren: falls noch verspätete Bytes eines
  // früheren, getimeouteten Zyklus dort liegen, würden sie sonst als Teil
  // der neuen 13-Byte-Antwort fehlinterpretiert (Byteanzahl würde trotzdem
  // stimmen, Inhalt wäre aber Datenmüll).
  FSerial.Purge;

  if not SendByte(BILZ_CMD_LIVE) then Exit;

  Got := FSerial.RecvBufferEx(@Buf[0], SizeOf(Buf), BILZ_READ_TIMEOUT);
  // Diagnose: Rohbytes protokollieren, aber nur bei Änderung (sonst 2 Zeilen/s)
  if Got > 0 then
  begin
    HexLine := HexDump(Buf, Got);
    if HexLine <> FLastLiveHex then
    begin
      FLastLiveHex := HexLine;
      DebugLog(Format('%s ReadLive: %d/%d Byte: %s', [FPort, Got, SizeOf(Buf), HexLine]));
    end;
  end
  else if FLastLiveHex <> '-' then
  begin
    FLastLiveHex := '-';
    DebugLog(Format('%s ReadLive: keine Antwort', [FPort]));
  end;
  if CheckFaultReply(Buf, Got, ACtrl) then Exit;
  if Got <> SizeOf(Buf) then
  begin
    FLastError := Format('Live-Antwort unvollständig (%d/%d Byte)', [Got, SizeOf(Buf)]);
    ACtrl.CommOk := False;
    Exit;
  end;

  // Byte 0..5 = Ist je Kanal, Byte 6..11 = Soll-Spiegelwerte (nur zur Kontrolle,
  // Soll bleibt vom Nutzer/SendParams maßgeblich), Byte 12 = Trailer (0x7F).
  for I := 0 to 2 do
    ACtrl.Channels[I].Ist := Buf[I*2] or (Buf[I*2 + 1] shl 8);

  ACtrl.CommOk := True;
  Result := True;
end;

// Baut das 28-Byte-Sendepaket aus ACtrl in ABuf. Kein Warten, keine
// Übertragung – reine Pufferbefüllung, wiederverwendet von SendParams
// (blockierend) und PrepareSend (nicht-blockierend).
procedure TBilzSerial.BuildSendBuffer(ACtrl: TControllerUnit;
  out ABuf: array of Byte);
var
  Blk: TBilzBlock;
begin
  ParamsToBlock(ACtrl, FTrailerRaw[0], FTrailerRaw[1], Blk);
  ABuf[0] := BILZ_CMD_SEND;
  Move(Blk[0], ABuf[1], SizeOf(Blk));
end;

function TBilzSerial.SendParams(ACtrl: TControllerUnit): Boolean;
var
  Buf: array[0..BILZ_SEND_LEN - 1] of Byte;
begin
  Result := False;
  if not FConnected then begin FLastError := 'Nicht verbunden'; Exit; end;
  if not FHeaderValid then
  begin
    FLastError := 'Parameter zuerst lesen (ReadParams) – Header unbekannt';
    Exit;
  end;

  if not CheckFaultBeforeSend then Exit;

  BuildSendBuffer(ACtrl, Buf);

  Result := TransmitPacket(Buf) = trOk;
  if Result then
    DrainStrayBytes(300, 1500);  // verspätete Restbytes abwarten/verwerfen
end;

function TBilzSerial.PrepareSend(ACtrl: TControllerUnit): Boolean;
begin
  Result := False;
  if not FConnected then begin FLastError := 'Nicht verbunden'; Exit; end;
  if FDeviceBusy then
  begin
    FLastError := 'Steuerung läuft gerade an – Senden erst möglich, wenn sie angelaufen ist';
    Exit;
  end;
  if not FHeaderValid then
  begin
    FLastError := 'Parameter zuerst lesen (ReadParams) – Header unbekannt';
    Exit;
  end;

  BuildSendBuffer(ACtrl, FPendingBuf);
  FPendingActive  := True;
  FPendingStart   := Now;
  // erster Versuch soll sofort beim nächsten PollSend erfolgen, nicht erst
  // nach einer Cooldown-Periode -> LastTry weit in die Vergangenheit legen
  FPendingLastTry := IncSecond(Now, -60);
  Result := True;
end;

function TBilzSerial.PollSend: TSendPollResult;
begin
  // Nicht-blockierender Sende-Retry: pro Aufruf (aus einem Timer-Tick) ein Sende-/ACK-Versuch,
  // höchstens alle BILZ_RETRY_COOLDOWN_MS (alte Steuerung, nicht im Sekundentakt senden).
  // Die Steuerung ist meist sofort empfangsbereit, ignoriert das Paket aber gelegentlich
  // kommentarlos (bis zu ~35 Min. beobachtet): bei ausbleibendem ACK nach der Cooldown-Zeit
  // erneut versuchen, statt einen Fehler zu melden.
  Result := sprWaiting;
  if not FPendingActive then Exit;
  if MilliSecondsBetween(Now, FPendingLastTry) < BILZ_RETRY_COOLDOWN_MS then Exit;
  FPendingLastTry := Now;
  DebugLog('PollSend: Versuch startet');

  // Meldet die Steuerung einen Fehler (Status 1..7), wird nicht gesendet –
  // wie in BILZ.exe. Retry bringt hier nichts, erst Ursache beheben + Reset.
  if not CheckFaultBeforeSend then
  begin
    FPendingActive := False;
    Result := sprSendError;
    Exit;
  end;

  // Sequenz wie BILZ.exe: 0x30 allein -> Echo 0x30
  // -> 27 Byte einzeln -> ACK 0x30. Bei ausbleibendem Echo/ACK einfach nach
  // der Cooldown-Zeit erneut versuchen (Steuerung "beschäftigt").
  DebugLog(Format('%s Senden: %s', [FPort, HexDump(FPendingBuf, SizeOf(FPendingBuf))]));
  case TransmitPacket(FPendingBuf) of
    trOk:
      begin
        DrainStrayBytes(300, 1500);  // verspätete Restbytes abwarten/verwerfen
        FPendingActive := False;
        Move(FPendingBuf[0], FLastSent[0], SizeOf(FLastSent));
        FLastSentValid := True;
        Result := sprSuccess;
      end;
    trSendError:
      begin
        FPendingActive := False;
        Result := sprSendError;
      end;
    // trNoEcho / trNoAck: sprWaiting bleibt, nächster Tick versucht erneut
  end;
end;

procedure TBilzSerial.CancelSend;
begin
  FPendingActive := False;
end;

function TBilzSerial.PendingElapsedSec: Integer;
begin
  if FPendingActive then
    Result := Round((Now - FPendingStart) * 24 * 60 * 60)
  else
    Result := 0;
end;

// ── Port-Enumeration ──────────────────────────────────────────────────────────

procedure GetAvailablePorts(AList: TStrings);
begin
  AList.Clear;
  AList.CommaText := GetSerialPortNames;  // liest HKLM\HARDWARE\DEVICEMAP\SERIALCOMM
end;

// ── Adapter-Namen aus dem Geräte-Manager ──────────────────────────────────────

var
  GPortDesc: TStringList = nil;   // 'COM3=USB Serial Port'

// Durchsucht HKLM\SYSTEM\CurrentControlSet\Enum bis in die Tiefe der Geräteinstanz
// (Enum\<Bus>\<Gerät>\<Instanz>) nach 'FriendlyName' der Form 'Name (COMn)'.
procedure ScanEnumKey(AReg: TRegistry; const APath: string; ADepth: Integer);
var
  Names: TStringList;
  I, P, Q: Integer;
  FN, Port: string;
begin
  if not AReg.OpenKeyReadOnly(APath) then Exit;
  try
    if AReg.ValueExists('FriendlyName') then
    begin
      FN := AReg.ReadString('FriendlyName');
      P := 0;
      for I := 1 to Length(FN) - 3 do              // letzte Fundstelle von '(COM'
        if (FN[I] = '(') and (UpperCase(Copy(FN, I + 1, 3)) = 'COM') then P := I;
      if P > 0 then
      begin
        Q := Pos(')', Copy(FN, P, Length(FN)));
        if Q > 0 then
        begin
          Port := UpperCase(Copy(FN, P + 1, Q - 2));
          if GPortDesc.IndexOfName(Port) < 0 then
            GPortDesc.Values[Port] := Trim(Copy(FN, 1, P - 1));
        end;
      end;
    end;
    if ADepth >= 3 then Exit;
    Names := TStringList.Create;
    try
      AReg.GetKeyNames(Names);
    finally
      AReg.CloseKey;
    end;
  except
    Exit;
  end;
  try
    for I := 0 to Names.Count - 1 do
      ScanEnumKey(AReg, APath + '\' + Names[I], ADepth + 1);
  finally
    Names.Free;
  end;
end;

procedure RefreshPortDescriptions;
var
  Reg: TRegistry;
begin
  if GPortDesc = nil then GPortDesc := TStringList.Create;
  GPortDesc.Clear;
  Reg := TRegistry.Create(KEY_READ);
  try
    Reg.RootKey := HKEY_LOCAL_MACHINE;
    ScanEnumKey(Reg, '\SYSTEM\CurrentControlSet\Enum', 0);
  except
    // Anzeige ist nur Komfort – nie den Betrieb stören
  end;
  Reg.Free;
end;

function GetPortDescription(const APort: string): string;
begin
  if GPortDesc = nil then RefreshPortDescriptions;
  Result := GPortDesc.Values[UpperCase(Trim(APort))];
end;

end.
