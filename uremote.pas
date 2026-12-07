unit uremote;
// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 JaKSo – siehe LICENSE

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Math, ucontroller, uautotuner;

type
  // Erweiterte Befehle (Hardware, Dateien, Globalwerte) behandelt das Hauptformular.
  // Rückgabe True = Befehl erkannt, AMsg ist die Ergebnismeldung.
  TRemoteExtCommand = function(const ACmd: string; out AMsg: string): Boolean of object;
  // Zusatzzeilen pro Steuerung für die Statusdatei.
  TRemoteExtStatus  = function(AIdx: Integer): string of object;
  // Werte einer Steuerung wurden per Befehl geändert -> Oberfläche nachziehen.
  TRemoteAfterSet   = procedure(AIdx: Integer) of object;

  TBilzRemote = class
  private
    FOnExtCommand: TRemoteExtCommand;
    FOnExtStatus:  TRemoteExtStatus;
    FOnAfterSet:   TRemoteAfterSet;
    FCtrl:       array[0..1] of TControllerUnit;
    FCtrlCount:  Integer;
    FTuner:      TAutoTuner;
    FStatusFile: string;
    FCmdFile:    string;
    FResultFile: string;

    procedure ExecCommand(const ACmd: string);
    procedure WriteResult(const S: string);
    function  TunerPhaseName: string;
    function  BoolStr(B: Boolean): string;

  public
    constructor Create(const AStatusFile, ACmdFile, AResultFile: string);

    procedure SetControllers(A: TControllerUnit; B: TControllerUnit = nil);
    procedure SetTuner(ATuner: TAutoTuner);
    procedure WriteStatus;
    procedure CheckCommand;
    property OnExtCommand: TRemoteExtCommand read FOnExtCommand write FOnExtCommand;
    property OnExtStatus:  TRemoteExtStatus  read FOnExtStatus  write FOnExtStatus;
    property OnAfterSet:   TRemoteAfterSet   read FOnAfterSet   write FOnAfterSet;
  end;

implementation

const
  PHASE_NAMES: array[TTunerPhase] of string = (
    'Idle', 'Stillstand beobachten', 'Kp-Limit suchen',
    'Warte Auslenkung', 'Stoß nach oben', 'Stoß zurück', 'Einschwingen beobachten', 'Tn anpassen',
    'Fertig', 'Fehler'
  );

constructor TBilzRemote.Create(const AStatusFile, ACmdFile, AResultFile: string);
begin
  inherited Create;
  FStatusFile := AStatusFile;
  FCmdFile    := ACmdFile;
  FResultFile := AResultFile;
  FCtrlCount  := 0;
end;

procedure TBilzRemote.SetControllers(A: TControllerUnit; B: TControllerUnit);
begin
  FCtrl[0]   := A;
  FCtrl[1]   := B;
  FCtrlCount := IfThen(Assigned(B), 2, 1);
end;

procedure TBilzRemote.SetTuner(ATuner: TAutoTuner);
begin
  FTuner := ATuner;
end;

function TBilzRemote.BoolStr(B: Boolean): string;
begin
  if B then Result := 'ja' else Result := 'nein';
end;

function TBilzRemote.TunerPhaseName: string;
begin
  if Assigned(FTuner) then
    Result := PHASE_NAMES[FTuner.Phase]
  else
    Result := 'n/a';
end;

// ── Statusdatei schreiben ─────────────────────────────────────────────────────

procedure TBilzRemote.WriteStatus;
var
  SL: TStringList;
  I, K, Diff: Integer;
  DiffSign: string;
begin
  SL := TStringList.Create;
  try
    SL.Add('=== VIBROADJUST STATUS ' + FormatDateTime('yyyy-mm-dd hh:nn:ss', Now) + ' ===');
    SL.Add('');

    for I := 0 to FCtrlCount - 1 do
    begin
      SL.Add(Format('--- Steuerung %d ---', [I + 1]));
      SL.Add(Format('  Verbunden : %s   Port: %s',
        [BoolStr(FCtrl[I].Connected), FCtrl[I].ComPort]));
      SL.Add(Format('  Auslesen  : %s', [BoolStr(FCtrl[I].Running)]));
      if FCtrl[I].Failure then
        SL.Add(Format('  FAILURE   : %s  (nur per Reset zu beheben)',
          [FailureCauseText(FCtrl[I].FailureCause)]));
      SL.Add(Format('  Kp=%.2f  Tn=%.2f  (alle Kanaele gleich)',
        [FCtrl[I].Channels[0].Kp, FCtrl[I].Channels[0].Tn]));
      SL.Add(Format('  Dither: %d Hz / %d mA   Fenster: %d Dig',
        [FCtrl[I].Globals.DitherFreq, FCtrl[I].Globals.DitherStrom,
         FCtrl[I].Globals.Fenster]));
      if Assigned(FOnExtStatus) then SL.Add(FOnExtStatus(I));
      SL.Add('  Kanaele:');
      for K := 0 to 2 do
      begin
        Diff := Round(FCtrl[I].Channels[K].Ist) - FCtrl[I].Channels[K].Soll;
        if Diff >= 0 then DiffSign := '+' else DiffSign := '';
        SL.Add(Format('    K%d  Soll=%3d  Ist=%3d  Diff=%s%d  Status=%-8s  Kp=%.2f  Tn=%.2f',
          [K + 1,
           FCtrl[I].Channels[K].Soll,
           Round(FCtrl[I].Channels[K].Ist),
           DiffSign, Diff,
           ChStatusText(FCtrl[I].Channels[K].Status),
           FCtrl[I].Channels[K].Kp,
           FCtrl[I].Channels[K].Tn]));
      end;
      SL.Add('');
    end;

    if Assigned(FTuner) and (FTuner.Phase <> tpIdle) then
    begin
      SL.Add('--- Auto-Tuner ---');
      SL.Add(Format('  Phase    : %s', [TunerPhaseName]));
      SL.Add(Format('  Aktiv    : Steuerung %d', [FTuner.ActiveCtrl + 1]));
      SL.Add(Format('  Kopplung : %d%%', [Round(FTuner.CouplingIdx * 100)]));
      SL.Add(Format('  Status   : %s', [FTuner.StatusMsg]));
      if FTuner.LogLines.Count > 0 then
      begin
        SL.Add('  Letzte Einträge:');
        SL.Add('    ' + FTuner.LogLines[FTuner.LogLines.Count - 1]);
        if FTuner.LogLines.Count > 1 then
          SL.Add('    ' + FTuner.LogLines[FTuner.LogLines.Count - 2]);
      end;
      SL.Add('');
    end;

    SL.Add('=== BEFEHLE (in bilz_cmd.txt schreiben) ===');
    SL.Add('  start <1|2>                  Auslesen starten');
    SL.Add('  stop <1|2>                   Auslesen stoppen');
    SL.Add('  connect <1|2> <COM-Port>     Verbinden');
    SL.Add('  disconnect <1|2>             Trennen');
    SL.Add('  set kp <stg> <kanal> <wert>  z.B.: set kp 1 1 2.50');
    SL.Add('  set tn <stg> <kanal> <wert>  z.B.: set tn 1 2 1.60');
    SL.Add('  set soll <stg> <kanal> <wert>');
    SL.Add('  reset <1|2>                  Reset (einziger Weg aus Failure)');
    SL.Add('  failure <1|2> <ursache>      Failure simulieren, z.B.: failure 1 entlueftet');
    SL.Add('    Ursachen: kabelbruch1|2|3, speisespannung, netzdruck, kurzschluss,');
    SL.Add('              entlueftet, kommunikation, none');
    SL.Add('  autotune start | stop | excited');
    SL.Add('  --- Hardware / Dateien / Globalwerte ---');
    SL.Add('  hwconnect <stg> <COM-Port>   echte Verbindung, liest danach die Parameter');
    SL.Add('  guiconnect <stg> <COM-Port>  wie Klick auf Verbinden (im Hintergrund, abbrechbar)');
    SL.Add('  guicancel <stg>              Verbindungsaufbau abbrechen');
    SL.Add('  aligngroup <stg> <delta>     alle 3 Sollwerte einer Steuerung um delta verschieben (wie Ausrichten)');
    SL.Add('  hwdisconnect <stg>');
    SL.Add('  read <stg>                   Parameter aus der Steuerung lesen');
    SL.Add('  send <stg>                   Parameter an die Steuerung senden (asynchron)');
    SL.Add('  reset <stg>                  bei echter Verbindung: Reset der Hardware');
    SL.Add('  load <stg> <Pfad>            .blz/.dat/.ini laden');
    SL.Add('  save <stg> <Pfad>            .blz/.dat/.ini speichern');
    SL.Add('  setg <name> <stg> <wert>     name: dither_freq|dither_strom|ramp_vorab|');
    SL.Add('                               ramp_steig|fenster|rampfahrt (ein/aus)');
    SL.Add('  ports                        verfuegbare COM-Ports');
    SL.Add('  screenshot <Pfad.png>        Fenster als Bild speichern');
    SL.Add('  size <breite> <hoehe> | maximize | restore   Fenstergroesse');

    SL.SaveToFile(FStatusFile);
  finally
    SL.Free;
  end;
end;

// ── Befehlsdatei lesen ────────────────────────────────────────────────────────

procedure TBilzRemote.CheckCommand;
var
  SL: TStringList;
  Cmd: string;
begin
  if not FileExists(FCmdFile) then Exit;
  SL := TStringList.Create;
  try
    try
      SL.LoadFromFile(FCmdFile);
    except
      Exit;
    end;
    DeleteFile(FCmdFile);
    Cmd := Trim(SL.Text);
    if Cmd <> '' then
      ExecCommand(Cmd);
  finally
    SL.Free;
  end;
end;

// ── Befehlsausführung ─────────────────────────────────────────────────────────

procedure TBilzRemote.WriteResult(const S: string);
var
  SL: TStringList;
begin
  SL := TStringList.Create;
  try
    SL.Add(FormatDateTime('[hh:nn:ss] ', Now) + S);
    SL.SaveToFile(FResultFile);
  finally
    SL.Free;
  end;
end;

procedure TBilzRemote.ExecCommand(const ACmd: string);
var
  Parts:  TStringList;
  Verb:   string;
  StgIdx, ChIdx, ValI: Integer;
  Val:    Double;
  FS:     TFormatSettings;
  ExtMsg: string;
begin
  FS                 := DefaultFormatSettings;
  FS.DecimalSeparator := '.';   // Punkt als Dezimaltrenner (unabhängig von Windows-Einstellung)

  Parts := TStringList.Create;
  try
    Parts.Delimiter       := ' ';
    Parts.StrictDelimiter := True;
    Parts.DelimitedText   := LowerCase(Trim(ACmd));
    if Parts.Count = 0 then Exit;
    Verb := Parts[0];

    // Erweiterte Befehle zuerst (Hardware lesen/senden, Dateien, Globalwerte)
    if Assigned(FOnExtCommand) and FOnExtCommand(Trim(ACmd), ExtMsg) then
      WriteResult(ExtMsg)

    // start <stg>
    else if (Verb = 'start') and (Parts.Count >= 2)
       and TryStrToInt(Parts[1], StgIdx)
       and (StgIdx >= 1) and (StgIdx <= FCtrlCount) then
    begin
      FCtrl[StgIdx-1].StartRun;
      WriteResult(Format('OK: Steuerung %d – Auslesen gestartet', [StgIdx]));
    end

    // stop <stg>
    else if (Verb = 'stop') and (Parts.Count >= 2)
            and TryStrToInt(Parts[1], StgIdx)
            and (StgIdx >= 1) and (StgIdx <= FCtrlCount) then
    begin
      FCtrl[StgIdx-1].StopRun;
      WriteResult(Format('OK: Steuerung %d – Auslesen gestoppt', [StgIdx]));
    end

    // connect <stg> <port>
    else if (Verb = 'connect') and (Parts.Count >= 3)
            and TryStrToInt(Parts[1], StgIdx)
            and (StgIdx >= 1) and (StgIdx <= FCtrlCount) then
    begin
      FCtrl[StgIdx-1].Connect(Parts[2]);
      WriteResult(Format('OK: Steuerung %d verbunden mit %s', [StgIdx, Parts[2]]));
    end

    // disconnect <stg>
    else if (Verb = 'disconnect') and (Parts.Count >= 2)
            and TryStrToInt(Parts[1], StgIdx)
            and (StgIdx >= 1) and (StgIdx <= FCtrlCount) then
    begin
      FCtrl[StgIdx-1].Disconnect;
      WriteResult(Format('OK: Steuerung %d getrennt', [StgIdx]));
    end

    // set kp/tn/soll <stg> <kanal> <wert>
    else if (Verb = 'set') and (Parts.Count >= 5)
            and TryStrToInt(Parts[2], StgIdx)
            and TryStrToInt(Parts[3], ChIdx)
            and (StgIdx >= 1) and (StgIdx <= FCtrlCount)
            and (ChIdx >= 1) and (ChIdx <= 3) then
    begin
      if (Parts[1] = 'kp') and TryStrToFloat(Parts[4], Val, FS) then
      begin
        Val := Max(0.01, Min(19.99, Val));
        FCtrl[StgIdx-1].Channels[ChIdx-1].Kp := Val;
        WriteResult(Format('OK: Stg%d K%d Kp=%.2f gesetzt', [StgIdx, ChIdx, Val]));
        if Assigned(FOnAfterSet) then FOnAfterSet(StgIdx-1);
      end
      else if (Parts[1] = 'tn') and TryStrToFloat(Parts[4], Val, FS) then
      begin
        Val := Max(0.01, Min(19.99, Val));
        FCtrl[StgIdx-1].Channels[ChIdx-1].Tn := Val;
        WriteResult(Format('OK: Stg%d K%d Tn=%.2f gesetzt', [StgIdx, ChIdx, Val]));
        if Assigned(FOnAfterSet) then FOnAfterSet(StgIdx-1);
      end
      else if (Parts[1] = 'soll') and TryStrToInt(Parts[4], ValI) then
      begin
        ValI := Max(0, Min(990, ValI));
        FCtrl[StgIdx-1].Channels[ChIdx-1].Soll := EnsureRange(ValI, 10, 990);   // sichere Werte; 0 würde auf POTI schalten
        WriteResult(Format('OK: Stg%d K%d Soll=%d gesetzt', [StgIdx, ChIdx, ValI]));
        if Assigned(FOnAfterSet) then FOnAfterSet(StgIdx-1);
      end
      else
        WriteResult('FEHLER: Unbekannter Parameter oder ungültiger Wert – ' + ACmd);
    end

    // reset <stg>
    else if (Verb = 'reset') and (Parts.Count >= 2)
            and TryStrToInt(Parts[1], StgIdx)
            and (StgIdx >= 1) and (StgIdx <= FCtrlCount) then
    begin
      FCtrl[StgIdx-1].Reset;
      WriteResult(Format('OK: Steuerung %d – Reset ausgeführt', [StgIdx]));
    end

    // failure <stg> <ursache>
    else if (Verb = 'failure') and (Parts.Count >= 3)
            and TryStrToInt(Parts[1], StgIdx)
            and (StgIdx >= 1) and (StgIdx <= FCtrlCount) then
    begin
      if Parts[2] = 'kabelbruch1' then
        FCtrl[StgIdx-1].SetFailure(fcKabelbruch1)
      else if Parts[2] = 'kabelbruch2' then
        FCtrl[StgIdx-1].SetFailure(fcKabelbruch2)
      else if Parts[2] = 'kabelbruch3' then
        FCtrl[StgIdx-1].SetFailure(fcKabelbruch3)
      else if Parts[2] = 'speisespannung' then
        FCtrl[StgIdx-1].SetFailure(fcSpeisespannung)
      else if Parts[2] = 'netzdruck' then
        FCtrl[StgIdx-1].SetFailure(fcNetzdruck)
      else if Parts[2] = 'kurzschluss' then
        FCtrl[StgIdx-1].SetFailure(fcKurzschluss)
      else if Parts[2] = 'entlueftet' then
        FCtrl[StgIdx-1].SetFailure(fcEntlueftet)
      else if Parts[2] = 'kommunikation' then
        FCtrl[StgIdx-1].SetFailure(fcKommunikation)
      else if Parts[2] = 'none' then
        FCtrl[StgIdx-1].SetFailure(fcNone)
      else
      begin
        WriteResult('FEHLER: Unbekannte Ursache – ' + Parts[2]);
        Exit;
      end;
      WriteResult(Format('OK: Stg%d Failure gesetzt: %s',
        [StgIdx, FailureCauseText(FCtrl[StgIdx-1].FailureCause)]));
    end

    // autotune start | stop | excited
    else if (Verb = 'autotune') and (Parts.Count >= 2) and Assigned(FTuner) then
    begin
      if Parts[1] = 'start' then
      begin
        FTuner.Start;
        WriteResult('OK: Auto-Tune gestartet');
      end
      else if Parts[1] = 'stop' then
      begin
        FTuner.Stop;
        WriteResult('OK: Auto-Tune gestoppt');
      end
      else if Parts[1] = 'excited' then
      begin
        FTuner.UserExcited;
        WriteResult('OK: Auslenkung gemeldet');
      end
      else
        WriteResult('FEHLER: Unbekannter autotune-Befehl: ' + Parts[1]);
    end

    else
      WriteResult('FEHLER: Unbekannter Befehl – ' + ACmd);

  finally
    Parts.Free;
  end;
end;

end.
