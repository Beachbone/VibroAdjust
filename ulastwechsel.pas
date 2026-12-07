unit ulastwechsel;
// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 JaKSo – siehe LICENSE

// Aufzeichnung "Lastwechsel": Die Maschine wird (von Hand oder im Betrieb) verfahren, die Software
// zeichnet die Abweichung Ist - Soll aller 6 Kanäle auf und wertet aus, wie weit der Istwert
// ausgelenkt wurde, wie lange er bis zurück ins Band brauchte und ob er nachgeschwungen ist.
// Die Ergebnisse stehen in bilz_lastwechsel.log - zusammen mit den aktuellen Reglerwerten,
// damit sich Läufe vor und nach dem Auto-Tuner (oder an einer anderen Anlage) vergleichen lassen.

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Math, StrUtils, ucontroller;

const
  LW_MAX_TICKS  = 600;   // 5 Minuten bei 2 Hz
  LW_BASE_TICKS = 10;    // 5 s Ruhephase vor dem Verfahren = Bezugswert
  LW_CALM_TICKS = 20;    // 10 s im Band nach der Auslenkung = Ereignis vorbei

type
  TLoadRecorder = class
  private
    FCtrl:     array[0..1] of TControllerUnit;
    FActive:   Boolean;
    FFinished: Boolean;           // Aufzeichnung ist von selbst zu Ende gegangen (Ereignis vorbei oder Zeit um)
    FN:        Integer;
    FDev:      array[0..1, 0..2, 0..LW_MAX_TICKS - 1] of Single;
    FStarted:  TDateTime;
    FSummary:  string;
    FLogFile:  string;
    function  Analyze: string;
    function  EventDone: Boolean;
    procedure Finish;
    function  Band(CI: Integer): Double;
    function  Thr(CI: Integer): Double;
  public
    constructor Create(const ALogFile: string);
    procedure SetControllers(A, B: TControllerUnit);
    procedure Start;
    procedure Stop;                // von Hand beenden
    procedure Tick;                // alle 500 ms
    function  TakeResult: string;  // Ergebnis abholen (leer, wenn keins da ist)
    property  Active:   Boolean read FActive;
    property  Finished: Boolean read FFinished;
    property  Ticks:    Integer read FN;
  end;

implementation

constructor TLoadRecorder.Create(const ALogFile: string);
begin
  inherited Create;
  FLogFile := ALogFile;
end;

procedure TLoadRecorder.SetControllers(A, B: TControllerUnit);
begin
  FCtrl[0] := A;
  FCtrl[1] := B;
end;

function TLoadRecorder.Band(CI: Integer): Double;
begin
  Result := Max(3, Max(1, FCtrl[CI].Globals.Fenster));
end;

function TLoadRecorder.Thr(CI: Integer): Double;
begin
  Result := Max(5, 4 * Max(1, FCtrl[CI].Globals.Fenster));
end;

procedure TLoadRecorder.Start;
begin
  FN        := 0;
  FActive   := True;
  FFinished := False;
  FSummary  := '';
  FStarted  := Now;
end;

procedure TLoadRecorder.Stop;
begin
  if FActive then Finish;
end;

procedure TLoadRecorder.Finish;
begin
  FActive  := False;
  FSummary := Analyze;
end;

function TLoadRecorder.TakeResult: string;
begin
  Result   := FSummary;
  FSummary := '';
  FFinished := False;
end;

// Ereignis vorbei: es gab eine Auslenkung und danach LW_CALM_TICKS lang bei allen Kanälen Ruhe
function TLoadRecorder.EventDone: Boolean;
var
  C, K, I, S: Integer;
  B: Double;
  Seen: Boolean;
begin
  Result := False;
  if FN < LW_BASE_TICKS + LW_CALM_TICKS then Exit;
  Seen := False;
  for C := 0 to 1 do
    if FCtrl[C].Connected then
      for K := 0 to 2 do
      begin
        B := 0;
        for I := 0 to LW_BASE_TICKS - 1 do B := B + FDev[C, K, I];
        B := B / LW_BASE_TICKS;
        for I := LW_BASE_TICKS to FN - 1 do
          if Abs(FDev[C, K, I] - B) > Thr(C) then Seen := True;
        // auffällig in den letzten LW_CALM_TICKS?
        S := FN - LW_CALM_TICKS;
        for I := S to FN - 1 do
          if Abs(FDev[C, K, I] - B) > Band(C) then Exit;
      end;
  Result := Seen;
end;

procedure TLoadRecorder.Tick;
var
  C, K: Integer;
begin
  if not FActive then Exit;
  for C := 0 to 1 do
    for K := 0 to 2 do
      if FCtrl[C].Connected then
        FDev[C, K, FN] := FCtrl[C].Channels[K].Ist - FCtrl[C].Channels[K].Soll
      else
        FDev[C, K, FN] := 0;
  Inc(FN);
  if (FN >= LW_MAX_TICKS) or EventDone then
  begin
    Finish;
    FFinished := True;
  end;
end;

// Auswertung je Kanal. Rückgabe: mehrzeiliger Text (auch ins Log geschrieben)
function TLoadRecorder.Analyze: string;
var
  C, K, I, S, E, PeakI, Cross, LastSign, Sg: Integer;
  B, D, Peak, Dur, DurPeak: Double;
  Line: string;
  Dv: array[0..LW_MAX_TICKS - 1] of Single;   // Abweichung nach Median-Filter (Einzel-Ausreißer raus)

  SL: TStringList;
  F: TextFile;

  // Median aus drei Werten
  function Med3(A, X, Y: Double): Double;
  var
    Tmp: Double;
  begin
    if A > X then begin Tmp := A; A := X; X := Tmp; end;
    if X > Y then X := Y;
    if A > X then Result := A else Result := X;
  end;

begin
  SL := TStringList.Create;
  try
    SL.Add(Format('Lastwechsel-Aufzeichnung %s – %d s',
      [FormatDateTime('dd.mm.yyyy hh:nn:ss', FStarted), FN div 2]));
    if FN < LW_BASE_TICKS + 2 then
    begin
      SL.Add('Zu kurz aufgezeichnet (mindestens 5 s Ruhe vor dem Verfahren nötig).');
      Result := SL.Text;
      Exit;
    end;
    for C := 0 to 1 do
    begin
      if not FCtrl[C].Connected then Continue;
      SL.Add(Format('Steuerung %d: Kp %.2f · Tn %.2f · Dither %d Hz / %d mA · Fenster %d Dig · Rampe %s',
        [C + 1, FCtrl[C].Channels[0].Kp, FCtrl[C].Channels[0].Tn, FCtrl[C].Globals.DitherFreq,
         FCtrl[C].Globals.DitherStrom, FCtrl[C].Globals.Fenster,
         IfThen(FCtrl[C].Globals.RampFahrt, Format('%d s', [FCtrl[C].Globals.RampSteig]), 'AUS')]));
      for K := 0 to 2 do
      begin
        // Einzelne Fehlmessungen (z. B. ein Takt mit Istwert 0) sind keine Auslenkung:
        // Median über drei Takte, die echte Bewegung dauert immer länger als einen Takt
        for I := 0 to FN - 1 do
          if (I = 0) or (I = FN - 1) then
            Dv[I] := FDev[C, K, I]
          else
            Dv[I] := Med3(FDev[C, K, I - 1], FDev[C, K, I], FDev[C, K, I + 1]);
        B := 0;
        for I := 0 to LW_BASE_TICKS - 1 do B := B + Dv[I];
        B := B / LW_BASE_TICKS;
        S := -1; E := -1; PeakI := -1; Peak := 0;
        for I := LW_BASE_TICKS to FN - 1 do
        begin
          D := Dv[I] - B;
          if (S < 0) and (Abs(D) > Thr(C)) then S := I;
          if Abs(D) > Band(C) then E := I;
          if (S >= 0) and (Abs(D) > Abs(Peak)) then
          begin
            Peak  := D;
            PeakI := I;
          end;
        end;
        if S < 0 then
        begin
          SL.Add(Format('  Kanal %d: keine Auslenkung über %.0f Dig erkannt', [K + 1, Thr(C)]));
          Continue;
        end;
        Dur     := (E - S + 1) * 0.5;      // Gesamtdauer der Störung (inkl. Verfahren von Hand)
        DurPeak := (E - PeakI) * 0.5;      // von der Spitze bis zurück im Band = eigentliche Erholzeit
        // Nachschwingen: Vorzeichenwechsel außerhalb des Bandes nach der Spitze
        Cross := 0;
        LastSign := 0;
        for I := PeakI to FN - 1 do
        begin
          D := Dv[I] - B;
          if Abs(D) > Band(C) then
          begin
            if D > 0 then Sg := 1 else Sg := -1;
            if (LastSign <> 0) and (Sg <> LastSign) then Inc(Cross);
            LastSign := Sg;
          end;
        end;
        if (E >= FN - 1) then
          Line := 'noch nicht zurück im Band'
        else
          Line := Format('nach der Spitze %.1f s bis zurück im Band (Störung gesamt %.1f s)', [DurPeak, Dur]);
        SL.Add(Format('  Kanal %d: Spitze %s%.0f Dig, %s, Nachschwingen %d',
          [K + 1, IfThen(Peak >= 0, '+', '−'), Abs(Peak), Line, Cross]));
      end;
    end;
    Result := Trim(SL.Text);
    try
      AssignFile(F, FLogFile);
      if FileExists(FLogFile) then Append(F) else Rewrite(F);
      try
        WriteLn(F, Result);
        WriteLn(F, '');
      finally
        CloseFile(F);
      end;
    except
    end;
  finally
    SL.Free;
  end;
end;

end.
