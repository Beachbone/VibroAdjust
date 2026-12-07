unit uautotuner;
// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 JaKSo – siehe LICENSE

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Math, ucontroller;

const
  TUNE_OBS_TICKS  = 60;    // 30 Sekunden bei 2 Hz
  TUNE_KP_STEP    = 0.10;  // 10 % beim Reduzieren
  TUNE_KP_SEEK    = 0.30;  // Kp-Suche: +30 % je Schritt (5 % reichten nie bis zu einer Grenze)
  TUNE_KP_MAXFAC  = 3.0;   // Suchbereich: höchstens das Dreifache des Ausgangs-Kp
  TUNE_TN_STEP    = 0.10;
  TUNE_MAX_REDUCE = 6;
  TUNE_MAX_SEEK   = 6;
  TUNE_MAX_ROUNDS = 3;     // Iterationsrunden bei 2 Steuerungen
  // Keine Begrenzung gegenüber dem Startwert – nur der Bereich, den die Steuerung überhaupt kennt
  TUNE_VAL_MIN    = 0.05;
  TUNE_VAL_MAX    = 19.99;
  // Beruhigung nach dem Senden wird GEMESSEN (Ticks zu 0,5 s): ruhig = alle drei Kanäle der
  // gesendeten Steuerung liegen TUNE_STABLE_TICKS lang im Band (mind. ±TUNE_BAND_MIN Dig oder Fenster).
  // Es gibt nur eine Mindest- und eine Höchstzeit. Einschwing-Transient nach dem Senden ~20 s (bis +10 Dig),
  // nach Tn-Erhöhung deutlich länger (+57 Dig) → Tn bekommt mehr Zeit.
  TUNE_STABLE_TICKS  = 20;    // 10 s im Band = beruhigt
  TUNE_BAND_MIN      = 3;     // Dig
  TUNE_SETTLE_KP     = 16;    // Mindestzeit nach Kp-Änderung: 8 s
  TUNE_SETTLE_KP_MAX = 180;   // Höchstzeit: 90 s
  TUNE_SETTLE_TN     = 40;    // Mindestzeit nach Tn-Änderung: 20 s
  TUNE_SETTLE_TN_MAX = 240;   // Höchstzeit: 120 s
  TUNE_EXCITE_MIN    = 5;     // Dig: ab dieser Abweichung gilt die Maschine als ausgelenkt (von Hand sind nur ca. 11 Dig möglich, das Dither-Rauschen liegt bei 1-2 Dig)
  TUNE_EXCITE_WIN    = 4;     // oder das 4-fache des Fensters, je nachdem was größer ist
  TUNE_STEP_DIG      = 10;    // Sollwert-Stoß in Dig (wie der Stoßtest vom 26.10.: klar über dem Dither-Rauschen, schonend)
  TUNE_STEP_OVER     = 0.3;   // Überschwingen > 30 % des Stoßes → Tn erhöhen
  TUNE_OSC_SD_MIN    = 1.0;   // Dig: Schwingung erst ab dieser Streuung (Dither-Rauschen liegt bei 0,2-0,5 Dig)
  TUNE_OSC_P2P_MIN   = 5;     // Dig: oder Spitze-Spitze ab diesem Wert
  TUNE_KP_SAFETY     = 0.80;  // Endwert = 80 % des höchsten stabil getesteten Kp (Sicherheitsabstand zur Schwinggrenze)
  TUNE_SETTLE_SLOW   = 3.0;   // Beruhigung > 3x länger als im Schritt davor (und > 20 s) = Zeichen für die Grenze

  // Ventil-Verschleiß-Erkennung (Empfehlung, kein Auto-Fix)
  STAIR_FLAT_MAX    = 0.5;   // Dig – Ist gilt zwischen zwei Ticks als "unbewegt"
  STAIR_JUMP_MIN    = 3.0;   // Dig – Sprunghöhe die als "Treppenstufe" zählt
  STAIR_FLAT_RATIO  = 0.6;   // Anteil flacher Ticks, ab dem ein Treppenmuster gilt
  KP_DEVIATION_WARN = 0.30;  // 30 % Abweichung vom bisherigen Kp löst Empfehlung aus

type
  TTunerPhase = (
    tpIdle,
    tpObserveStill,     // Stillstandsverhalten beobachten
    tpSeekKpLimit,      // Kp-Grenze suchen
    tpWaitExcitation,   // Warten: User soll auslenken
    tpStepUp,           // Sollwert-Stoß nach oben, Reaktion messen
    tpStepDown,         // Sollwert zurück, Reaktion messen
    tpObserveReturn,    // Rückkehr zum Sollwert beobachten
    tpAdjustTn,         // Tn anpassen
    tpDone,
    tpFailed
  );

  // Sendet die Werte einer Steuerung an die Anlage (Start, läuft asynchron); False = Fehler
  TTunerApplyEvent = function(CI: Integer; out Err: string): Boolean of object;
  // True, solange die Übertragung zu dieser Steuerung noch läuft
  TTunerBusyEvent  = function(CI: Integer): Boolean of object;

  TAutoTuner = class
  private
    FDirty:      array[0..1] of Boolean;   // geänderte Werte, noch nicht gesendet
    FApplyCur:   Integer;                  // Steuerung, zu der gerade gesendet wird (-1 = keine)
    FSettleActive: Boolean;                // Beruhigung nach dem Senden wird gerade gemessen
    FSettleCI:   Integer;                  // gesendete Steuerung
    FSettleElapsed, FSettleStable, FSettleMin, FSettleMax: Integer;
    FSettleNeed: Integer;                  // Mindestzeit nach der nächsten Übertragung
    FPrevSettle: Double;                   // Beruhigungszeit des vorigen Schritts (s), 0 = keine
    FSollStart:  array[0..1, 0..2] of Integer;   // Sollwerte vom Start (für den Stoß und das Zurückstellen)
    FStepSent:   Boolean;                  // Stoß der aktuellen Phase wurde gesetzt
    FStepMode:   Boolean;                  // Tn-Entscheidung stammt aus dem Sollwert-Stoß
    FStepPeak:   Double;                   // größtes Überschwingen im aktuellen Stoß (Dig, in Stoßrichtung)
    FUpTime, FUpPeak: Double;              // Messwerte des Stoßes nach oben
    FLastSettleT: Double;                  // zuletzt gemessene Beruhigungszeit (s)
    FTnTried:    array[0..1] of Boolean;   // Tn dieser Steuerung wurde schon einmal geändert (Wirkung wird beim nächsten Besuch bewertet)
    FTnFixed:    array[0..1] of Boolean;   // Tn-Anpassung dieser Steuerung ist abgeschlossen
    FTnPrevVal, FTnPrevPeak, FTnPrevTime: array[0..1] of Double;   // Tn und Stoßmesswerte vor der letzten Änderung
    FPrevKp:     Double;                   // Kp vor der letzten Erhöhung = letzter stabil getesteter Wert
    FKpDone:     array[0..1] of Boolean;   // Kp-Suche dieser Steuerung ist abgeschlossen: weitere Runden ändern Kp nicht mehr
    FVerifying:  Boolean;                  // Kontrolle des letzten Tn-Schritts per Stoß läuft
    FBeforeTime, FBeforePeak, FPrevTn: Double;   // Messwerte und Tn vor dem letzten Tn-Schritt
    FExciteHits: Integer;                  // Takte in Folge mit deutlicher Abweichung (Auslenkung erkannt ab 1)
    FWaitTicks:  Integer;                  // Wartezeit auf die Auslenkung
    FSettleBad:  Boolean;                  // letzte Beruhigung: nicht ruhig geworden oder deutlich länger als davor
    FOnApply:    TTunerApplyEvent;
    FOnBusy:     TTunerBusyEvent;
    FCtrl:       array[0..1] of TControllerUnit;
    FCtrlCount:  Integer;

    FPhase:      TTunerPhase;
    FActive:     Integer;      // aktiver Controller-Index
    FRound:      Integer;      // Iterationsrunde
    FReduceCnt:  Integer;
    FSeekSteps:  Integer;

    FKpInit:     array[0..1] of Double;
    FTnInit:     array[0..1] of Double;
    FKpStart:    array[0..1, 0..2] of Double;   // Ausgangswerte je Kanal, für das Zurückstellen
    FTnStart:    array[0..1, 0..2] of Double;
    FStdDevRef:  Double;

    FBuf:        array[0..1, 0..TUNE_OBS_TICKS-1] of Double;
    FBufPos:     Integer;
    FBufFull:    Boolean;

    FReturnTick: Integer;
    FPeakErr:    Double;
    FSettleTime: Double;
    FCoupling:   Double;

    FMsg:        string;
    FLog:        TStringList;

    FOnStatus:     TNotifyEvent;
    FOnNeedExcite: TNotifyEvent;
    FOnDone:       TNotifyEvent;

    function  ProcessApply: Boolean;
    function  InBand(CI: Integer): Boolean;
    function  CalcP2P(CI: Integer): Double;
    procedure SetStepSoll(CI: Integer; AUp: Boolean);
    procedure BeginExcitation;
    procedure FinishSettle(ASettled: Boolean);
    procedure MarkDirty(CI, ASettle: Integer);
    function  AvgError(CI: Integer): Double;
    function  CalcStdDev(CI: Integer): Double;
    function  CalcZeroCross(CI: Integer): Integer;
    function  IsSettled(CI: Integer): Boolean;
    function  GetFenster(CI: Integer): Double;
    function  DetectStaircase(CI: Integer): Boolean;
    procedure CheckKpDeviation(CI: Integer; NewKp: Double);
    procedure PushErrors;
    procedure ResetBuf;
    procedure Advance(P: TTunerPhase);
    procedure Notify(const S: string);
    procedure DoLog(const S: string);
    procedure SetKp(CI: Integer; V: Double);
    procedure SetTn(CI: Integer; V: Double);
    procedure SwitchController;
    procedure RestoreStart;

  public
    constructor Create;
    destructor  Destroy; override;

    procedure SetControllers(A: TControllerUnit; B: TControllerUnit = nil);
    procedure Start;
    procedure Stop;
    procedure Tick;
    procedure UserExcited;

    property Phase:        TTunerPhase  read FPhase;
    property ActiveCtrl:   Integer      read FActive;
    property CtrlCount:    Integer      read FCtrlCount;
    property CouplingIdx:  Double       read FCoupling;
    property StatusMsg:    string       read FMsg;
    property LogLines:     TStringList  read FLog;
    property OnStatus:     TNotifyEvent read FOnStatus      write FOnStatus;
    property OnNeedExcite: TNotifyEvent read FOnNeedExcite  write FOnNeedExcite;
    property OnDone:       TNotifyEvent read FOnDone        write FOnDone;
    property OnApply:      TTunerApplyEvent read FOnApply   write FOnApply;
    property OnBusy:       TTunerBusyEvent  read FOnBusy    write FOnBusy;
  end;

implementation

constructor TAutoTuner.Create;
begin
  inherited Create;
  FLog   := TStringList.Create;
  FPhase := tpIdle;
  FApplyCur := -1;
end;

destructor TAutoTuner.Destroy;
begin
  FLog.Free;
  inherited Destroy;
end;

procedure TAutoTuner.SetControllers(A: TControllerUnit; B: TControllerUnit);
begin
  FCtrl[0]   := A;
  FCtrl[1]   := B;
  FCtrlCount := IfThen(Assigned(B), 2, 1);
end;

// ── Berechnungen ──────────────────────────────────────────────────────────────

function TAutoTuner.AvgError(CI: Integer): Double;
var I: Integer;
begin
  Result := 0;
  if (CI < 0) or (CI >= FCtrlCount) or (FCtrl[CI] = nil) then Exit;
  for I := 0 to 2 do
    Result := Result + (FCtrl[CI].Channels[I].Ist - FCtrl[CI].Channels[I].Soll);
  Result := Result / 3.0;
end;

function TAutoTuner.CalcStdDev(CI: Integer): Double;
var
  I, N: Integer;
  S, M, Q: Double;
begin
  Result := 0;
  N := IfThen(FBufFull, TUNE_OBS_TICKS, FBufPos);
  if N < 2 then Exit;
  S := 0;
  for I := 0 to N - 1 do S := S + FBuf[CI, I];
  M := S / N;
  Q := 0;
  for I := 0 to N - 1 do Q := Q + Sqr(FBuf[CI, I] - M);
  Result := Sqrt(Q / (N - 1));
end;

function TAutoTuner.CalcZeroCross(CI: Integer): Integer;
var I, N: Integer;
begin
  Result := 0;
  N := IfThen(FBufFull, TUNE_OBS_TICKS, FBufPos);
  if N < 2 then Exit;
  for I := 1 to N - 1 do
    if (FBuf[CI, I-1] >= 0) <> (FBuf[CI, I] >= 0) then
      Inc(Result);
end;

function TAutoTuner.IsSettled(CI: Integer): Boolean;
// Stabil = der Fehler lag im gesamten Beobachtungsfenster (30 s) durchgängig innerhalb ±Fenster.
// Das deckt sich mit der OK/Warnung/Fehler-Statusanzeige. Nulldurchgänge zählen nicht: Der
// Dither erzeugt laufend Vorzeichenwechsel, auch wenn die Steuerung längst im Fenster liegt.
var
  F: Double;
  I: Integer;
begin
  Result := False;
  if not FBufFull then Exit;
  // Mindestens ±TUNE_BAND_MIN: bei Fenster 1 hätte schon ein Versatz von 2 Dig (ohne Schwingung,
  // σ=0,2) als „schwingt" gegolten und Kp grundlos gesenkt
  F := Max(TUNE_BAND_MIN, GetFenster(CI));
  for I := 0 to TUNE_OBS_TICKS - 1 do
    if Abs(FBuf[CI, I]) > F then Exit;
  Result := True;
end;

function TAutoTuner.GetFenster(CI: Integer): Double;
begin
  if (CI < 0) or (CI >= FCtrlCount) or (FCtrl[CI] = nil) then
    Result := 10
  else
    // Kein Ersatzwert bei engem Fenster: reale Steuerungen nutzen legitim 1 Dig.
    Result := Max(1, FCtrl[CI].Globals.Fenster);
end;

function TAutoTuner.DetectStaircase(CI: Integer): Boolean;
var
  I, N, FlatCnt, JumpCnt: Integer;
  D: Double;
begin
  // Heuristik: Ventil klemmt (Stick-Slip) → Ist bleibt mehrere Ticks unbewegt
  // und springt dann sprunghaft weiter, statt sich kontinuierlich anzunähern.
  Result  := False;
  N       := IfThen(FBufFull, TUNE_OBS_TICKS, FBufPos);
  if N < 6 then Exit;
  FlatCnt := 0;
  JumpCnt := 0;
  for I := 1 to N - 1 do
  begin
    D := Abs(FBuf[CI, I] - FBuf[CI, I-1]);
    if D < STAIR_FLAT_MAX then Inc(FlatCnt)
    else if D > STAIR_JUMP_MIN then Inc(JumpCnt);
  end;
  Result := (JumpCnt > 0) and (FlatCnt / (N - 1) > STAIR_FLAT_RATIO);
end;

procedure TAutoTuner.CheckKpDeviation(CI: Integer; NewKp: Double);
var
  Ratio: Double;
begin
  // Vergleich gegen den zu Tuning-Beginn geladenen Kp (kein Langzeit-Archiv
  // nötig) – starke Abweichung deutet auf verändertes Ventilverhalten hin.
  if FKpInit[CI] <= 0 then Exit;
  Ratio := NewKp / FKpInit[CI];
  if (Ratio < 1 - KP_DEVIATION_WARN) or (Ratio > 1 + KP_DEVIATION_WARN) then
    DoLog(Format('Empfehlung Stg. %d: Kp weicht stark vom bisherigen Wert ab (%.2f → %.2f) – Ventil/Dither prüfen',
      [CI+1, FKpInit[CI], NewKp]));
end;

procedure TAutoTuner.PushErrors;
var I: Integer;
begin
  for I := 0 to FCtrlCount - 1 do
    FBuf[I, FBufPos] := AvgError(I);
  FBufPos := (FBufPos + 1) mod TUNE_OBS_TICKS;
  if (FBufPos = 0) and not FBufFull then FBufFull := True;
end;

procedure TAutoTuner.ResetBuf;
begin
  FBufPos  := 0;
  FBufFull := False;
end;

procedure TAutoTuner.Advance(P: TTunerPhase);
begin
  FPhase := P;
  if P = tpWaitExcitation then
  begin
    FExciteHits := 0;
    FWaitTicks  := 0;
  end;
  ResetBuf;
  if Assigned(FOnStatus) then FOnStatus(Self);
end;

procedure TAutoTuner.Notify(const S: string);
begin
  FMsg := S;
  if Assigned(FOnStatus) then FOnStatus(Self);
end;

procedure TAutoTuner.DoLog(const S: string);
begin
  FLog.Add(FormatDateTime('[hh:nn:ss] ', Now) + S);
  Notify(S);
end;

procedure TAutoTuner.SetKp(CI: Integer; V: Double);
var I: Integer; Chg: Boolean;
begin
  V := Max(TUNE_VAL_MIN, Min(TUNE_VAL_MAX, V));
  Chg := False;
  for I := 0 to 2 do
  begin
    if Abs(FCtrl[CI].Channels[I].Kp - V) > 0.004 then Chg := True;
    FCtrl[CI].Channels[I].Kp := V;
  end;
  if Chg then MarkDirty(CI, TUNE_SETTLE_KP);
end;

procedure TAutoTuner.SetTn(CI: Integer; V: Double);
var I: Integer; Chg: Boolean;
begin
  V := Max(TUNE_VAL_MIN, Min(TUNE_VAL_MAX, V));
  Chg := False;
  for I := 0 to 2 do
  begin
    if Abs(FCtrl[CI].Channels[I].Tn - V) > 0.004 then Chg := True;
    FCtrl[CI].Channels[I].Tn := V;
  end;
  if Chg then MarkDirty(CI, TUNE_SETTLE_TN);
end;

procedure TAutoTuner.MarkDirty(CI, ASettle: Integer);
begin
  FDirty[CI]   := True;
  FSettleNeed  := Max(FSettleNeed, ASettle);
end;

// Gibt True zurück, solange der Tuner auf die Anlage warten muss (Senden läuft)
function TAutoTuner.ProcessApply: Boolean;
var
  CI: Integer;
  Err: string;
begin
  Result := False;
  if FApplyCur >= 0 then
  begin
    if Assigned(FOnBusy) and FOnBusy(FApplyCur) then Exit(True);
    FSettleCI := FApplyCur;
    FApplyCur := -1;           // Übertragung fertig → Anlage beruhigen lassen (Dauer wird gemessen)
    FSettleActive  := True;
    FSettleElapsed := 0;
    FSettleStable  := 0;
    FSettleMin := FSettleNeed;
    if FSettleNeed >= TUNE_SETTLE_TN then FSettleMax := TUNE_SETTLE_TN_MAX else FSettleMax := TUNE_SETTLE_KP_MAX;
    FSettleNeed := 0;
    ResetBuf;
  end;
  for CI := 0 to FCtrlCount - 1 do
    if FDirty[CI] then
    begin
      FDirty[CI] := False;
      if Assigned(FOnApply) then
      begin
        if FOnApply(CI, Err) then
        begin
          FApplyCur := CI;
          Exit(True);
        end;
        DoLog(Format('Senden an Steuerung %d fehlgeschlagen: %s', [CI + 1, Err]));
        FDirty[0] := False; FDirty[1] := False;
        if not (FPhase in [tpIdle, tpDone, tpFailed]) then
        begin
          RestoreStart;                 // nur im Programm – die Anlage hat nichts angenommen
          FDirty[0] := False; FDirty[1] := False;
          FPhase := tpFailed;
          if Assigned(FOnDone) then FOnDone(Self);
        end;
        Exit(False);
      end;
    end;
end;

// Kp und Tn aller Kanäle auf die Werte vom Start zurückstellen; wo sich etwas
// geändert hat, werden sie anschließend wieder an die Anlage gesendet
procedure TAutoTuner.RestoreStart;
var CI, I: Integer;
begin
  for CI := 0 to FCtrlCount - 1 do
    for I := 0 to 2 do
    begin
      if (FCtrl[CI].Channels[I].Kp <> FKpStart[CI, I]) or
         (FCtrl[CI].Channels[I].Tn <> FTnStart[CI, I]) then
        FDirty[CI] := True;
      if FCtrl[CI].Channels[I].Soll <> FSollStart[CI, I] then
        FDirty[CI] := True;
      FCtrl[CI].Channels[I].Kp   := FKpStart[CI, I];
      FCtrl[CI].Channels[I].Tn   := FTnStart[CI, I];
      FCtrl[CI].Channels[I].Soll := FSollStart[CI, I];
    end;
end;

// Spitze-Spitze-Schwankung der Beobachtungsphase (Dig)
function TAutoTuner.CalcP2P(CI: Integer): Double;
var
  I, N: Integer;
  Lo, Hi: Double;
begin
  Result := 0;
  N := IfThen(FBufFull, TUNE_OBS_TICKS, FBufPos);
  if N < 2 then Exit;
  Lo := FBuf[CI, 0];
  Hi := Lo;
  for I := 1 to N - 1 do
  begin
    Lo := Min(Lo, FBuf[CI, I]);
    Hi := Max(Hi, FBuf[CI, I]);
  end;
  Result := Hi - Lo;
end;

// Sollwerte aller drei Kanäle um den Stoß anheben oder auf den Startwert zurücksetzen
procedure TAutoTuner.SetStepSoll(CI: Integer; AUp: Boolean);
var
  I, V: Integer;
begin
  for I := 0 to 2 do
  begin
    V := FSollStart[CI, I];
    if AUp then V := Min(990, V + TUNE_STEP_DIG);
    FCtrl[CI].Channels[I].Soll := V;
  end;
  MarkDirty(CI, TUNE_SETTLE_TN);   // Stoß wirkt wie eine Tn-Änderung: längere Mindestzeit
end;

// Kp ist festgelegt: jetzt die Anlage anregen – von selbst per Sollwert-Stoß
procedure TAutoTuner.BeginExcitation;
begin
  Advance(tpStepUp);
  FStepSent := False;
  FStepPeak := 0;
  FStepMode := True;
  DoLog(Format('Stg. %d: Stoß +%d Dig auf alle Kanäle', [FActive + 1, TUNE_STEP_DIG]));
end;

// Liegen alle drei Kanäle einer Steuerung gerade im Band um den Sollwert?
function TAutoTuner.InBand(CI: Integer): Boolean;
var
  I: Integer;
  B: Double;
begin
  Result := False;
  if (CI < 0) or (CI >= FCtrlCount) or (FCtrl[CI] = nil) then Exit;
  B := Max(TUNE_BAND_MIN, GetFenster(CI));
  for I := 0 to 2 do
    if Abs(FCtrl[CI].Channels[I].Ist - FCtrl[CI].Channels[I].Soll) > B then Exit;
  Result := True;
end;

// Beruhigungsmessung abschließen: Zeit ins Log, Bewertung für den Kp-Suchlauf merken
procedure TAutoTuner.FinishSettle(ASettled: Boolean);
var
  T: Double;
begin
  FSettleActive := False;
  if ASettled then
    T := (FSettleElapsed - FSettleStable) * 0.5
  else
    T := FSettleElapsed * 0.5;
  FLastSettleT := T;
  FSettleBad := not ASettled;
  if ASettled then
  begin
    if (T > 20) and (FPrevSettle > 0) and (T > TUNE_SETTLE_SLOW * Max(FPrevSettle, 5)) then
      FSettleBad := True;
    FPrevSettle := T;
  end;
  if FPhase in [tpIdle, tpDone, tpFailed] then Exit;
  if ASettled then
  begin
    if FSettleBad then
      DoLog(Format('Stg. %d: beruhigt nach %.0f s – deutlich länger als im Schritt davor', [FSettleCI + 1, T]))
    else
      DoLog(Format('Stg. %d: beruhigt nach %.0f s', [FSettleCI + 1, T]));
  end
  else
    DoLog(Format('Stg. %d: nicht beruhigt nach %.0f s (Höchstzeit)', [FSettleCI + 1, T]));
  ResetBuf;
end;

procedure TAutoTuner.SwitchController;
begin
  FActive    := 1 - FActive;
  FReduceCnt := 0;
  FSeekSteps := 0;
  FStdDevRef := 0;
  FPrevSettle := 0;
  FSettleBad := False;
  DoLog(Format('Wechsel zu Steuerung %d (Runde %d)', [FActive + 1, FRound]));
  Advance(tpObserveStill);
end;

// ── Öffentliche API ───────────────────────────────────────────────────────────

procedure TAutoTuner.Start;
var I, J: Integer;
begin
  if FCtrlCount = 0 then Exit;
  FLog.Clear;
  FPhase     := tpIdle;
  FActive    := 0;
  FRound     := 0;
  FCoupling  := 0;
  FReduceCnt := 0;
  FSeekSteps := 0;
  FStdDevRef := 0;
  FApplyCur  := -1;
  FSettleActive := False;
  FSettleNeed := 0;
  FPrevSettle := 0;
  FSettleBad  := False;
  FStepSent   := False;
  FStepMode   := False;
  FVerifying  := False;
  FKpDone[0]  := False;
  FKpDone[1]  := False;
  FTnTried[0] := False;
  FTnTried[1] := False;
  FTnFixed[0] := False;
  FTnFixed[1] := False;
  FDirty[0]  := False;
  FDirty[1]  := False;
  ResetBuf;
  // Kp/Tn wirken in der Steuerung nur, wenn ihre Quelle EEPROM ist (nicht JUMPER/POTI)
  for I := 0 to FCtrlCount - 1 do
    if FCtrl[I].RealHardware then
      for J := 0 to 2 do
        if (FCtrl[I].Channels[J].KpSrc <> psEEPROM) or (FCtrl[I].Channels[J].TnSrc <> psEEPROM) then
        begin
          DoLog(Format('Steuerung %d, Kanal %d: Kp/Tn-Quelle ist nicht EEPROM – die Auto-Optimierung ' +
            'würde nichts bewirken. Bitte erst auf EEPROM stellen und senden.', [I + 1, J + 1]));
          FPhase := tpFailed;
          if Assigned(FOnDone) then FOnDone(Self);
          Exit;
        end;
  for I := 0 to FCtrlCount - 1 do
  begin
    FKpInit[I] := FCtrl[I].Channels[0].Kp;
    FTnInit[I] := FCtrl[I].Channels[0].Tn;
    for J := 0 to 2 do
    begin
      FKpStart[I, J] := FCtrl[I].Channels[J].Kp;
      FTnStart[I, J] := FCtrl[I].Channels[J].Tn;
      FSollStart[I, J] := FCtrl[I].Channels[J].Soll;
    end;
  end;
  DoLog(Format('Auto-Tune gestartet – %d Steuerung(en)', [FCtrlCount]));
  Advance(tpObserveStill);
end;

procedure TAutoTuner.Stop;
var Running: Boolean;
begin
  Running := not (FPhase in [tpIdle, tpDone, tpFailed]);
  FPhase := tpIdle;
  if Running then
  begin
    RestoreStart;
    FLog.Add(FormatDateTime('[hh:nn:ss] ', Now) + 'Abgebrochen – Kp/Tn werden auf die Ausgangswerte zurückgestellt und gesendet');
    Notify('Gestoppt – Ausgangswerte wiederhergestellt');
    if Assigned(FOnDone) then FOnDone(Self);   // Oberfläche neu einlesen
  end
  else
    Notify('Gestoppt');
end;

procedure TAutoTuner.UserExcited;
begin
  if FPhase <> tpWaitExcitation then Exit;
  DoLog(Format('Stg. %d: Auslenkung – beobachte Rückkehr', [FActive + 1]));
  FReturnTick := 0;
  FPeakErr    := 0;
  FBufPos     := 0;
  FBufFull    := False;
  FPhase      := tpObserveReturn;
  if Assigned(FOnStatus) then FOnStatus(Self);
end;

// ── Tick (alle 500 ms) ────────────────────────────────────────────────────────

procedure TAutoTuner.Tick;
var
  SD, CurKp, NewKp, CurTn, NewTn, Dev, Over: Double;
  I: Integer;
  Reverted: Boolean;
begin
  // Überschwingen im Sollwert-Stoß mitschreiben (positiv = über das Ziel hinaus, in Stoßrichtung)
  if (FPhase in [tpStepUp, tpStepDown]) and FStepSent and (FCtrl[FActive] <> nil) then
    for I := 0 to 2 do
    begin
      Over := FCtrl[FActive].Channels[I].Ist - FCtrl[FActive].Channels[I].Soll;
      if FPhase = tpStepDown then Over := -Over;
      FStepPeak := Max(FStepPeak, Over);
    end;

  // Geänderte Werte zuerst an die Anlage senden und sie sich beruhigen lassen –
  // auch nach Stop/Ende (Zurückstellen), deshalb vor der Phasenprüfung
  if ProcessApply then
  begin
    if not (FPhase in [tpIdle, tpDone, tpFailed]) then
      Notify(Format('Stg. %d – sende Werte an die Anlage…', [FActive + 1]));
    Exit;
  end;
  if FSettleActive then
  begin
    if FPhase in [tpIdle, tpDone, tpFailed] then
      FSettleActive := False       // Lauf ist zu Ende: nichts mehr messen
    else
    begin
      Inc(FSettleElapsed);
      if InBand(FSettleCI) then Inc(FSettleStable) else FSettleStable := 0;
      if (FSettleElapsed >= FSettleMin) and (FSettleStable >= TUNE_STABLE_TICKS) then
        FinishSettle(True)
      else if FSettleElapsed >= FSettleMax then
        FinishSettle(False)
      else
      begin
        Notify(Format('Stg. %d – Anlage beruhigt sich (%d s, %d s im Band)…',
          [FActive + 1, FSettleElapsed div 2, FSettleStable div 2]));
        Exit;
      end;
    end;
  end;

  // Auslenkung selbst erkennen: weicht ein Kanal deutlich vom Sollwert ab, beginnt die
  // Beobachtung der Rückkehr von selbst – der Knopf „Ausgelenkt" ist nur noch Notlösung
  if (FPhase = tpWaitExcitation) and (FCtrl[FActive] <> nil) then
  begin
    Dev := 0;
    for I := 0 to 2 do
      Dev := Max(Dev, Abs(FCtrl[FActive].Channels[I].Ist - FCtrl[FActive].Channels[I].Soll));
    if Dev > Max(TUNE_EXCITE_MIN, TUNE_EXCITE_WIN * GetFenster(FActive)) then
      Inc(FExciteHits)
    else
      FExciteHits := 0;
    Inc(FWaitTicks);
    if FExciteHits >= 1 then
    begin
      DoLog(Format('Stg. %d: Auslenkung erkannt (%.0f Dig)', [FActive + 1, Dev]));
      UserExcited;
    end
    else
      Notify(Format('Stg. %d stabil – bitte Maschine jetzt auslenken (der Tuner erkennt es selbst) · wartet seit %d s',
        [FActive + 1, FWaitTicks div 2]));
    Exit;
  end;

  if FPhase in [tpIdle, tpDone, tpFailed, tpWaitExcitation] then Exit;
  if FCtrl[FActive] = nil then Exit;

  PushErrors;

  case FPhase of

    tpObserveStill:
    begin
      if not FBufFull then
      begin
        Notify(Format('Stg. %d – Stillstand beobachten (%d/%ds)…',
          [FActive+1, FBufPos div 2, TUNE_OBS_TICKS div 2]));
        Exit;
      end;

      if (FCtrlCount = 2) and (FRound > 0) then
        FCoupling := Min(1.0, CalcStdDev(1 - FActive) / Max(1.0, GetFenster(1 - FActive)));

      if IsSettled(FActive) then
      begin
        if DetectStaircase(FActive) then
          DoLog(Format('Empfehlung Stg. %d: Treppenstufen-Muster erkannt – Ventil klemmt vermutlich, Dither erhöhen',
            [FActive+1]));
        FStdDevRef := CalcStdDev(FActive);
        FSeekSteps := 0;
        if FKpDone[FActive] then
        begin
          // Kp wird nur im ersten Durchgang angehoben – sonst wüchse er in jeder Runde weiter
          DoLog(Format('Stg. %d: stabil (σ=%.1f) – Kp bleibt (Suche abgeschlossen), weiter mit dem Stoß', [FActive+1, FStdDevRef]));
          BeginExcitation;
        end
        else
        begin
          DoLog(Format('Stg. %d: stabil (σ=%.1f) – suche Kp-Limit', [FActive+1, FStdDevRef]));
          CurKp := FCtrl[FActive].Channels[0].Kp;
          FPrevKp := CurKp;
          SetKp(FActive, Min(CurKp * (1 + TUNE_KP_SEEK), FKpInit[FActive] * TUNE_KP_MAXFAC));
          Advance(tpSeekKpLimit);
        end;
      end
      else
      begin
        Inc(FReduceCnt);
        if FReduceCnt > TUNE_MAX_REDUCE then
        begin
          RestoreStart;
          DoLog(Format('Stg. %d: Stabilisierung nicht möglich – Kp/Tn auf Ausgangswerte zurückgestellt', [FActive+1]));
          Advance(tpFailed);
          if Assigned(FOnDone) then FOnDone(Self);
          Exit;
        end;
        CurKp := FCtrl[FActive].Channels[0].Kp;
        NewKp := CurKp * (1 - TUNE_KP_STEP);
        SetKp(FActive, NewKp);
        DoLog(Format('Stg. %d: schwingt (σ=%.1f, ZC=%d) → Kp=%.2f',
          [FActive+1, CalcStdDev(FActive), CalcZeroCross(FActive), NewKp]));
        Advance(tpObserveStill);
      end;
    end;

    tpSeekKpLimit:
    begin
      if not FBufFull then
      begin
        Notify(Format('Stg. %d – Kp-Limit suchen, Schritt %d/%d…',
          [FActive+1, FSeekSteps+1, TUNE_MAX_SEEK]));
        Exit;
      end;

      SD    := CalcStdDev(FActive);
      CurKp := FCtrl[FActive].Channels[0].Kp;

      // Schwingung = deutlich größere Schwankung (Streuung oder Spitze-Spitze), nicht Nulldurchgänge:
      // der Dither erzeugt laufend Nulldurchgänge um den Sollwert, auch ohne Schwingung
      if (SD > Max(2 * FStdDevRef, Max(TUNE_OSC_SD_MIN, GetFenster(FActive)))) or
         (CalcP2P(FActive) > Max(TUNE_OSC_P2P_MIN, 4 * GetFenster(FActive))) or FSettleBad then
      begin
        NewKp := TUNE_KP_SAFETY * FPrevKp;
        SetKp(FActive, NewKp);
        FKpDone[FActive] := True;
        DoLog(Format('Stg. %d: Schwingneigung bei Kp=%.2f → Kp=%.2f (%.0f %% des letzten stabilen Werts %.2f)',
          [FActive+1, CurKp, NewKp, TUNE_KP_SAFETY * 100, FPrevKp]));
        CheckKpDeviation(FActive, NewKp);
        BeginExcitation;
      end
      else if (FSeekSteps >= TUNE_MAX_SEEK) or (CurKp >= FKpInit[FActive] * TUNE_KP_MAXFAC - 0.005) then
      begin
        // Die Anlage schwingt bis zum Ende des Suchbereichs nicht (außer dem Dither-Rauschen):
        // Kp bleibt wie er war, hier ist keine Optimierung nötig
        NewKp := FKpInit[FActive];
        SetKp(FActive, NewKp);
        FKpDone[FActive] := True;
        DoLog(Format('Stg. %d: keine Schwingneigung bis Kp=%.2f – Kp bleibt bei %.2f (keine Optimierung nötig)',
          [FActive+1, CurKp, NewKp]));
        BeginExcitation;
      end
      else
      begin
        Inc(FSeekSteps);
        FStdDevRef := SD;
        FPrevKp := CurKp;
        NewKp := Min(CurKp * (1 + TUNE_KP_SEEK), FKpInit[FActive] * TUNE_KP_MAXFAC);
        SetKp(FActive, NewKp);
        DoLog(Format('Stg. %d: Kp=%.2f (σ=%.1f)', [FActive+1, NewKp, SD]));
        Advance(tpSeekKpLimit);
      end;
    end;

    tpStepUp, tpStepDown:
    begin
      if not FStepSent then
      begin
        // erster Takt der Phase: Sollwerte setzen, die Übertragung übernimmt der Kopf von Tick
        FStepSent := True;
        FStepPeak := 0;
        SetStepSoll(FActive, FPhase = tpStepUp);
        Exit;
      end;
      // Übertragung und Beruhigung sind durch (sonst wären wir oben ausgestiegen): Ergebnis festhalten
      if FPhase = tpStepUp then
      begin
        FUpTime := FLastSettleT;
        FUpPeak := FStepPeak;
        DoLog(Format('Stg. %d: Stoß nach oben – beruhigt nach %.0f s, Überschwingen %.0f Dig',
          [FActive + 1, FUpTime, FUpPeak]));
        Advance(tpStepDown);
        FStepSent := False;
      end
      else
      begin
        FSettleTime := Max(FUpTime, FLastSettleT);
        FPeakErr    := Max(FUpPeak, FStepPeak);
        DoLog(Format('Stg. %d: Stoß zurück – beruhigt nach %.0f s, Überschwingen %.0f Dig',
          [FActive + 1, FLastSettleT, FStepPeak]));
        if FVerifying then
        begin
          FVerifying := False;
          if (FSettleTime > FBeforeTime * 1.2 + 2) or (FPeakErr > FBeforePeak + 2) then
          begin
            SetTn(FActive, FPrevTn);
            DoLog(Format('Stg. %d: Kontrolle schlechter (%.0f s / %.0f Dig statt %.0f s / %.0f Dig) → zurück auf Tn=%.2f',
              [FActive + 1, FSettleTime, FPeakErr, FBeforeTime, FBeforePeak, FPrevTn]));
          end
          else
            DoLog(Format('Stg. %d: Kontrolle bestanden (%.0f s / %.0f Dig)', [FActive + 1, FSettleTime, FPeakErr]));
          DoLog('Auto-Tune abgeschlossen');
          Advance(tpDone);
          if Assigned(FOnDone) then FOnDone(Self);
        end
        else
          Advance(tpAdjustTn);
      end;
    end;

    tpObserveReturn:
    begin
      Inc(FReturnTick);
      FPeakErr := Max(FPeakErr, Abs(AvgError(FActive)));
      Notify(Format('Stg. %d – Einschwingen %.0fs, Peak=%.0f Dig…',
        [FActive+1, FReturnTick * 0.5, FPeakErr]));

      if FBufFull and IsSettled(FActive) then
      begin
        FSettleTime := FReturnTick * 0.5;
        DoLog(Format('Stg. %d: eingeschwungen in %.0fs (Peak=%.0f Dig)',
          [FActive+1, FSettleTime, FPeakErr]));
        if DetectStaircase(FActive) then
          DoLog(Format('Empfehlung Stg. %d: Treppenstufen-Muster beim Einschwingen erkannt – Ventil klemmt vermutlich, Dither erhöhen',
            [FActive+1]));
        Advance(tpAdjustTn);
      end
      else if FReturnTick > 240 then
      begin
        FSettleTime := FReturnTick * 0.5;
        DoLog(Format('Stg. %d: Timeout %.0fs (Peak=%.0f Dig) – passe Tn an',
          [FActive+1, FSettleTime, FPeakErr]));
        Advance(tpAdjustTn);
      end;
    end;

    tpAdjustTn:
    begin
      CurTn := FCtrl[FActive].Channels[0].Tn;
      NewTn := CurTn;
      Reverted := False;

      // War die letzte Tn-Änderung dieser Steuerung wirkungslos oder schlechter, geht Tn zurück
      // und wird nicht weiter verändert (z. B. Tn 1,62 → 1,78 → 1,96 ließ das Überschwingen bei 6 Dig)
      if FTnFixed[FActive] then
        DoLog(Format('Stg. %d: Tn=%.2f bleibt (Anpassung abgeschlossen)', [FActive+1, CurTn]))
      else if FStepMode and FTnTried[FActive] and
              (FPeakErr >= FTnPrevPeak[FActive] - 0.5) and (FSettleTime >= FTnPrevTime[FActive] * 0.9) then
      begin
        NewTn := FTnPrevVal[FActive];
        FTnFixed[FActive] := True;
        Reverted := True;
        DoLog(Format('Stg. %d: keine Verbesserung durch die Tn-Änderung (%.0f s / %.0f Dig statt %.0f s / %.0f Dig) → zurück auf Tn=%.2f',
          [FActive+1, FSettleTime, FPeakErr, FTnPrevTime[FActive], FTnPrevPeak[FActive], NewTn]));
      end
      else if FSettleTime > 30.0 then
      begin
        NewTn := CurTn * (1.0 - TUNE_TN_STEP);
        DoLog(Format('Stg. %d: zu langsam (%.0fs) → Tn=%.2f', [FActive+1, FSettleTime, NewTn]));
      end
      else if (FStepMode and (FPeakErr > Max(2 * GetFenster(FActive), TUNE_STEP_OVER * TUNE_STEP_DIG))) or
              ((not FStepMode) and (FPeakErr > GetFenster(FActive) * 4) and (FSettleTime < 6.0)) then
      begin
        NewTn := CurTn * (1.0 + TUNE_TN_STEP);
        DoLog(Format('Stg. %d: Überschwingen (%.0f Dig) → Tn=%.2f', [FActive+1, FPeakErr, NewTn]));
      end
      else
        DoLog(Format('Stg. %d: Tn=%.2f passt', [FActive+1, CurTn]));

      // Vor einer neuen Änderung Stand merken, damit der nächste Besuch die Wirkung bewerten kann
      if (not FTnFixed[FActive]) and (Abs(NewTn - CurTn) > 0.004) then
      begin
        FTnTried[FActive]    := True;
        FTnPrevVal[FActive]  := CurTn;
        FTnPrevPeak[FActive] := FPeakErr;
        FTnPrevTime[FActive] := FSettleTime;
      end;

      SetTn(FActive, NewTn);

      if (FCtrlCount = 2) and (FRound < TUNE_MAX_ROUNDS) then
      begin
        Inc(FRound);
        SwitchController;
      end
      else if FStepMode and (not Reverted) and (Abs(NewTn - CurTn) > 0.004) then
      begin
        // letzter Tn-Schritt: Wirkung noch einmal mit einem Stoß prüfen (schlechter → zurück)
        FVerifying   := True;
        FBeforeTime  := FSettleTime;
        FBeforePeak  := FPeakErr;
        FPrevTn      := CurTn;
        DoLog(Format('Stg. %d: Kontrolle des letzten Tn-Schritts (%.2f → %.2f) mit einem Stoß', [FActive + 1, CurTn, NewTn]));
        BeginExcitation;
      end
      else
      begin
        DoLog('Auto-Tune abgeschlossen');
        Advance(tpDone);
        if Assigned(FOnDone) then FOnDone(Self);
      end;
    end;

  end; // case
end;

end.
