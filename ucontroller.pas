unit ucontroller;
// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 JaKSo – siehe LICENSE

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Math, Graphics, uquality;

const
  TREND_SIZE = 90;

  // Statusfarben (TColor = BGR)
  clBrandBlue      = TColor($7B3800);  // #00387B Markenblau (wie im Programmzeichen)
  clBrandSilver    = TColor($F2F1F0);
  clStatusOK      = TColor($579B2E);
  clStatusWarnung = TColor($1F88D9);
  clStatusFehler  = TColor($3B3BD2);
  clStatusRegelt  = TColor($D75B2D);
  clStatusInaktiv = TColor($A4A09A);

  // Gültige Ditherfrequenzen
  DITHER_FREQS: array[0..5] of Integer = (21, 26, 32, 43, 64, 128);

  // Trendfarben
  clTrendK1 = TColor($D75B2D);
  clTrendK2 = TColor($1F9E6E);
  clTrendK3 = TColor($2E62C2);

type
  TChStatus = (csInaktiv, csOK, csWarnung, csFehler, csRegelt);

  // Fehlerursachen laut Service-Handbuch Kap. 7.4, Seite 11
  TFailureCause = (
    fcNone,
    fcKabelbruch1,
    fcKabelbruch2,
    fcKabelbruch3,
    fcSpeisespannung,
    fcNetzdruck,
    fcKurzschluss,
    fcEntlueftet,
    fcKommunikation
  );

  // Herkunft eines Kanalparameters auf der Reglerkarte (Festo NRK3-PI-24):
  // EEPROM = per Software/seriell gesetzt, JumperPoti = Steckbrücke/Potentiometer
  // auf der Platine (Software sendet dafür 0 als Platzhalter, siehe Bedienungsanleitung)
  TParamSource = (psEEPROM, psJumperPoti);

  TChannel = record
    Soll:   Integer;  // 10..990 Dig
    Ist:    Double;   // Livewert (intern Float, Anzeige gerundet)
    Kp:     Double;   // 0.01..19.99
    Tn:     Double;   // 0.01..19.99
    RampT:  Double;
    Status: TChStatus;
    KpSrc:   TParamSource;
    TnSrc:   TParamSource;
    SollSrc: TParamSource;
  end;

  TGlobalParams = record
    DitherFreq:  Integer;  // Hz: 21|26|32|43|64|128
    DitherStrom: Integer;  // mA: 0..500
    RampVorab:   Integer;  // Dig: 0..255
    RampSteig:   Integer;  // Dig/s: 4..300
    RampFahrt:   Boolean;  // Ein/Aus
    Fenster:     Integer;  // Dig: 0..255
  end;

  TRingBuffer = class
  private
    FData:  array[0..TREND_SIZE - 1] of Double;
    FCount: Integer;
    FHead:  Integer;
  public
    constructor Create;
    procedure Push(AValue: Double);
    procedure Clear;
    function  Item(AIndex: Integer): Double;
    property  Count: Integer read FCount;
  end;

  TControllerUnit = class
  public
    ComPort:      string;
    Connected:    Boolean;
    Running:      Boolean;
    SwMode:       Boolean;
    Channels:     array[0..2] of TChannel;
    Globals:      TGlobalParams;
    Trend:        array[0..2] of TRingBuffer;
    Failure:      Boolean;
    FailureCause: TFailureCause;
    RealHardware: Boolean;  // True = echte Serial-Verbindung (per userial.pas), sonst Simulation
    CommOk:       Boolean;  // True = letzte Lese-Anfrage wurde von der Hardware beantwortet
    AutoRun:      Boolean;  // True = Auslesen startet von selbst, sobald die Steuerung Daten sendet (False = vom Nutzer pausiert)
    LiveValid:    Boolean;  // True = Ist-Werte stammen aus einer erfolgreichen Live-Abfrage
    Quality:      TQuality; // Gütekennzahlen aus dem laufenden Betrieb (siehe uquality.pas)

    constructor Create;
    destructor  Destroy; override;

    procedure Step;
    procedure UpdateStatusFromIst;
    procedure Connect(const APort: string);
    procedure Disconnect;
    procedure StartRun;
    procedure StopRun;
    procedure Reset;
    procedure SetFailure(ACause: TFailureCause);
    procedure DefaultParams;
    procedure SaveToIni(const AFileName: string; const ASection: string);
    procedure LoadFromIni(const AFileName: string; const ASection: string);
  end;

function ChStatusColor(S: TChStatus): TColor;
function ChStatusText(S: TChStatus): string;
function FailureCauseText(C: TFailureCause): string;

implementation

uses
  IniFiles;

const
  STATUS_COLORS: array[TChStatus] of TColor = (
    clStatusInaktiv, clStatusOK, clStatusWarnung, clStatusFehler, clStatusRegelt
  );
  STATUS_TEXTS: array[TChStatus] of string = (
    'Inaktiv', 'OK', 'Warnung', 'Fehler', 'Regelt'
  );
  FAILURE_TEXTS: array[TFailureCause] of string = (
    '',
    'Kabelbruch Kanal 1',
    'Kabelbruch Kanal 2',
    'Kabelbruch Kanal 3',
    'Speisespannung unter 21 V',
    'Netzdruck zu niedrig',
    'Kurzschluss an einem Proportional-/Schaltventil',
    'Entlüftungstaste gedrückt',
    'Kommunikationsfehler'
  );

// ── TRingBuffer ───────────────────────────────────────────────────────────────

constructor TRingBuffer.Create;
begin
  inherited Create;
  Clear;
end;

procedure TRingBuffer.Push(AValue: Double);
begin
  FData[FHead] := AValue;
  FHead  := (FHead + 1) mod TREND_SIZE;
  if FCount < TREND_SIZE then Inc(FCount);
end;

procedure TRingBuffer.Clear;
begin
  FillChar(FData, SizeOf(FData), 0);
  FCount := 0;
  FHead  := 0;
end;

function TRingBuffer.Item(AIndex: Integer): Double;
var
  Oldest: Integer;
begin
  if FCount = 0 then begin Result := 0; Exit; end;
  Oldest := IfThen(FCount < TREND_SIZE, 0, FHead);
  Result := FData[(Oldest + AIndex) mod TREND_SIZE];
end;

// ── TControllerUnit ──────────────────────────────────────────────────────────

constructor TControllerUnit.Create;
var
  I: Integer;
begin
  inherited Create;
  for I := 0 to 2 do
    Trend[I] := TRingBuffer.Create;
  Quality := TQuality.Create;
  SwMode := True;
  DefaultParams;
end;

destructor TControllerUnit.Destroy;
var
  I: Integer;
begin
  Quality.Free;
  for I := 0 to 2 do
    Trend[I].Free;
  inherited Destroy;
end;

procedure TControllerUnit.DefaultParams;
var
  I: Integer;
begin
  Failure      := False;
  FailureCause := fcNone;
  RealHardware := False;
  Globals.DitherFreq  := 32;
  Globals.DitherStrom := 100;
  Globals.RampVorab   := 10;
  Globals.RampSteig   := 64;   // übliche Rampenzeit der Anlagen: 64 s
  Globals.RampFahrt   := True;  // Rampe normalerweise EIN (Abbruch durch Vorabschaltung)
  Globals.Fenster     := 10;
  for I := 0 to 2 do
  begin
    Channels[I].Soll   := 0;
    Channels[I].Ist    := 0.0;
    Channels[I].Kp     := 2.80;
    Channels[I].Tn     := 1.80;
    Channels[I].RampT  := 0.0;
    Channels[I].Status := csInaktiv;
    Channels[I].KpSrc   := psEEPROM;
    Channels[I].TnSrc   := psEEPROM;
    Channels[I].SollSrc := psEEPROM;
  end;
end;

procedure TControllerUnit.Step;
var
  I: Integer;
begin
  // Reine Simulation (Zufalls-Ist-Werte) – wird nur im Simulationsmodus
  // aufgerufen. Bei echter Hardware liefert stattdessen ReadLive (userial.pas)
  // die Ist-Werte, gefolgt von UpdateStatusFromIst.
  if not Connected or Failure then
  begin
    UpdateStatusFromIst;
    Exit;
  end;

  for I := 0 to 2 do
  begin
    if Running then
    begin
      Channels[I].Ist := Channels[I].Ist
        + (Channels[I].Soll - Channels[I].Ist) * 0.28
        + (Random - 0.5) * 3.0;
      if Random < 0.02 then
        Channels[I].Ist := Channels[I].Ist + (Random - 0.5) * 40;
      Channels[I].RampT := Channels[I].RampT + 0.5;
    end
    else
    begin
      Channels[I].Ist   := Channels[I].Ist + (Random - 0.5) * 0.6;
      Channels[I].RampT := 0.0;
    end;
  end;

  UpdateStatusFromIst;
end;

procedure TControllerUnit.UpdateStatusFromIst;
var
  I:     Integer;
  Diff:  Double;
  QDiff: array[0..2] of Double;
  QMask: Integer;
begin
  QMask := 0;
  for I := 0 to 2 do QDiff[I] := 0;
  // Ohne bestätigte Live-Antwort ist Ist ein Platzhalter (Ist = Soll bzw. 0):
  // ein Status daraus wäre erfunden ("OK" bei nicht antwortender Hardware).
  if not Connected or (RealHardware and not LiveValid and not Failure) then
  begin
    for I := 0 to 2 do
      Channels[I].Status := csInaktiv;
    Exit;
  end;

  // Bei Failure regelt die Steuerung nicht mehr (siehe Service-Handbuch) –
  // Ursache beheben allein reicht nicht, es bleibt bis zum Reset gesperrt.
  if Failure then
  begin
    Running := False;
    for I := 0 to 2 do
      Channels[I].Status := csFehler;
    Exit;
  end;

  for I := 0 to 2 do
  begin
    Diff := Channels[I].Ist - Channels[I].Soll;

    // "Regelt" (Rampe läuft) gibt es nur in der Simulation: Bei echter Hardware ist
    // der Rampenzustand nicht lesbar und RampT würde nie weiterlaufen – dann hätte
    // jeder Kanal dauerhaft "Regelt" gezeigt und nie OK/Warnung/Fehler.
    if (not RealHardware) and Running and Globals.RampFahrt and (Channels[I].RampT < 20.0) then
      Channels[I].Status := csRegelt
    else if Abs(Diff) <= 0.6 * Globals.Fenster then
      Channels[I].Status := csOK
    else if Abs(Diff) <= Globals.Fenster then
      Channels[I].Status := csWarnung
    else
      Channels[I].Status := csFehler;

    Trend[I].Push(Diff);
    QDiff[I] := Diff;
    if Channels[I].SollSrc = psEEPROM then QMask := QMask or (1 shl I);
  end;

  // Gütekennzahlen nur aus frischen Livewerten (nicht aus dem Stand einer Pause)
  if Running and ((not RealHardware) or LiveValid) then
    Quality.Push(Now * 86400.0, QDiff, QMask, Max(1, Globals.Fenster));
end;

procedure TControllerUnit.Connect(const APort: string);
var
  I: Integer;
begin
  ComPort   := APort;
  Connected := True;
  Running   := False;
  AutoRun   := True;
  LiveValid := False;
  CommOk    := False;
  Quality.Clear;
  for I := 0 to 2 do
  begin
    Channels[I].Ist    := Channels[I].Soll;
    Channels[I].RampT  := 0;
    // Inaktiv statt OK: Solange kein erfolgreicher Lese-/Live-Zugriff die
    // Verbindung bestätigt hat, ist "grün" irreführend (Port offen, Hardware antwortet nicht).
    Channels[I].Status := csInaktiv;
    Trend[I].Clear;
  end;
end;

procedure TControllerUnit.Disconnect;
var
  I: Integer;
begin
  Running      := False;
  Connected    := False;
  RealHardware := False;
  LiveValid    := False;
  CommOk       := False;
  Quality.Clear;
  for I := 0 to 2 do
  begin
    Channels[I].Status := csInaktiv;
    Trend[I].Clear;
  end;
end;

procedure TControllerUnit.StartRun;
begin
  // Ein Kommunikationsfehler (einzelne unbeantwortete Abfrage) sperrt die Steuerung
  // nicht – ein neuer Start probiert es erneut. Echte Geräte-Fehler bleiben bis Reset.
  if Failure and (FailureCause = fcKommunikation) then
  begin
    Failure      := False;
    FailureCause := fcNone;
  end;
  LiveValid := False;
  if Connected then Running := True;
end;

procedure TControllerUnit.StopRun;
begin
  AutoRun   := False;   // ausdrücklich angehalten: nicht von selbst wieder starten
  Running   := False;
  LiveValid := False;  // gestoppt: Anzeige-Werte sind nicht mehr aktuell
end;

procedure TControllerUnit.Reset;
var
  I: Integer;
begin
  Running := False;
  AutoRun := True;      // nach einem Reset wieder von selbst auslesen, sobald die Steuerung Daten sendet
  // Reset ist der einzige Weg aus Failure heraus – Beheben der Ursache
  // (z. B. Kabel wieder angeschlossen, Entlüften-Schalter zurückgeschaltet)
  // reicht laut Handbuch allein nicht.
  Failure      := False;
  FailureCause := fcNone;
  for I := 0 to 2 do
  begin
    Channels[I].Ist   := Channels[I].Soll;
    Channels[I].RampT := 0;
    Trend[I].Clear;
    if Connected and not RealHardware then
      Channels[I].Status := csOK
    else
      Channels[I].Status := csInaktiv;
  end;
end;

procedure TControllerUnit.SetFailure(ACause: TFailureCause);
begin
  Failure      := ACause <> fcNone;
  FailureCause := ACause;
end;

procedure TControllerUnit.SaveToIni(const AFileName, ASection: string);
var
  Ini: TIniFile;
  I:   Integer;
begin
  Ini := TIniFile.Create(AFileName);
  try
    Ini.WriteInteger(ASection, 'DitherFreq',  Globals.DitherFreq);
    Ini.WriteInteger(ASection, 'DitherStrom', Globals.DitherStrom);
    Ini.WriteInteger(ASection, 'RampVorab',   Globals.RampVorab);
    Ini.WriteInteger(ASection, 'RampSteig',   Globals.RampSteig);
    Ini.WriteBool   (ASection, 'RampFahrt',   Globals.RampFahrt);
    Ini.WriteInteger(ASection, 'Fenster',     Globals.Fenster);
    for I := 0 to 2 do
    begin
      Ini.WriteInteger(ASection, Format('K%d_Soll', [I]), Channels[I].Soll);
      Ini.WriteFloat  (ASection, Format('K%d_Kp',   [I]), Channels[I].Kp);
      Ini.WriteFloat  (ASection, Format('K%d_Tn',   [I]), Channels[I].Tn);
    end;
  finally
    Ini.Free;
  end;
end;

procedure TControllerUnit.LoadFromIni(const AFileName, ASection: string);
var
  Ini: TIniFile;
  I:   Integer;
begin
  if not FileExists(AFileName) then Exit;
  Ini := TIniFile.Create(AFileName);
  try
    Globals.DitherFreq  := Ini.ReadInteger(ASection, 'DitherFreq',  Globals.DitherFreq);
    Globals.DitherStrom := Ini.ReadInteger(ASection, 'DitherStrom', Globals.DitherStrom);
    Globals.RampVorab   := Ini.ReadInteger(ASection, 'RampVorab',   Globals.RampVorab);
    Globals.RampSteig   := Ini.ReadInteger(ASection, 'RampSteig',   Globals.RampSteig);
    Globals.RampFahrt   := Ini.ReadBool   (ASection, 'RampFahrt',   Globals.RampFahrt);
    Globals.Fenster     := Ini.ReadInteger(ASection, 'Fenster',     Globals.Fenster);
    for I := 0 to 2 do
    begin
      Channels[I].Soll := EnsureRange(Ini.ReadInteger(ASection, Format('K%d_Soll', [I]), Channels[I].Soll), 10, 990);
      Channels[I].Kp   := Ini.ReadFloat  (ASection, Format('K%d_Kp',   [I]), Channels[I].Kp);
      Channels[I].Tn   := Ini.ReadFloat  (ASection, Format('K%d_Tn',   [I]), Channels[I].Tn);
    end;
  finally
    Ini.Free;
  end;
end;

// ── Hilfsfunktionen ──────────────────────────────────────────────────────────

function ChStatusColor(S: TChStatus): TColor;
begin
  Result := STATUS_COLORS[S];
end;

function ChStatusText(S: TChStatus): string;
begin
  Result := STATUS_TEXTS[S];
end;

function FailureCauseText(C: TFailureCause): string;
begin
  Result := FAILURE_TEXTS[C];
end;

end.
