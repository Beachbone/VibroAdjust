unit uquality;
// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 JaKSo – siehe LICENSE

// Gütekennzahlen einer Steuerung aus dem laufenden Betrieb (ohne Eingriff in die Anlage):
// Anteil der Zeit im Fenster, Abweichung (Mittel/Max) und Erholungszeit nach Störungen.
// Grundlage für Beurteilung von Dither/Kp/Tn im normalen Betrieb, nicht per Sprungtest.

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Math;

const
  Q_WINDOW_SEC  = 300.0;   // Betrachtungszeitraum der Kennzahlen (5 min)
  Q_MAX_SAMPLES = 1200;    // Ringpuffer (5 min bei 0,5 s = 600 Proben, doppelte Reserve)
  Q_GAP_SEC     = 5.0;     // größere Lücke zwischen zwei Proben beendet ein Ereignis
  Q_EVENT_MIN   = 4;       // Mindestgröße (Dig) für eine Störung
  Q_QUIET_SEC   = 2.0;     // so lange muss die Anlage im Erholungsband bleiben
  Q_MAX_EVENTS  = 32;
  Q_MIN_SAMPLES = 20;      // darunter noch keine Aussage

type
  TQuality = class
  private
    FT:     array[0..Q_MAX_SAMPLES - 1] of Double;
    FD:     array[0..Q_MAX_SAMPLES - 1, 0..2] of Single;
    FMask:  array[0..Q_MAX_SAMPLES - 1] of Byte;   // Bit i = Kanal i hat gültigen Sollwert
    FFen:   array[0..Q_MAX_SAMPLES - 1] of Word;
    FHead:  Integer;                               // nächster Schreibindex
    FCount: Integer;
    FLastT: Double;
    FInEvent:    Boolean;
    FEventStart: Double;
    FQuietSince: Double;
    FEvEnd: array[0..Q_MAX_EVENTS - 1] of Double;
    FEvDur: array[0..Q_MAX_EVENTS - 1] of Double;
    FEvHead:  Integer;
    FEvCount: Integer;
    function  SampleIndex(AOrder: Integer): Integer;   // 0 = ältester
    procedure Expire(ANow: Double);
    procedure AddEvent(AEnd, ADuration: Double);
  public
    constructor Create;
    procedure Clear;
    // ADiff = Ist - Soll je Kanal; AMask: Bit i gesetzt = Kanal i verwenden
    procedure Push(ANow: Double; const ADiff: array of Double; AMask, AFenster: Integer);
    function  SampleCount: Integer;
    function  SpanSec: Double;
    function  InWindowPct: Double;          // alle gültigen Kanäle gleichzeitig im Fenster
    function  ChannelPct(ACh: Integer): Double;
    function  MaxDev: Double;
    function  MeanAbsDev: Double;
    function  EventCount: Integer;
    function  AvgRecovery: Double;          // -1 = keine Störung im Zeitraum
    function  LastRecovery: Double;         // -1 = keine
    function  InEvent: Boolean;
    function  Summary: string;
  end;

implementation

constructor TQuality.Create;
begin
  inherited Create;
  Clear;
end;

procedure TQuality.Clear;
begin
  FHead := 0;
  FCount := 0;
  FLastT := 0;
  FInEvent := False;
  FEventStart := 0;
  FQuietSince := -1;
  FEvHead := 0;
  FEvCount := 0;
end;

function TQuality.SampleIndex(AOrder: Integer): Integer;
begin
  Result := (FHead - FCount + AOrder + Q_MAX_SAMPLES * 2) mod Q_MAX_SAMPLES;
end;

procedure TQuality.Expire(ANow: Double);
var
  I, Idx, Drop: Integer;
begin
  while (FCount > 0) and (FT[SampleIndex(0)] < ANow - Q_WINDOW_SEC) do
    Dec(FCount);
  // Ereignisse außerhalb des Zeitraums verwerfen (ältestes zuerst)
  Drop := 0;
  for I := 0 to FEvCount - 1 do
  begin
    Idx := (FEvHead - FEvCount + I + Q_MAX_EVENTS * 2) mod Q_MAX_EVENTS;
    if FEvEnd[Idx] < ANow - Q_WINDOW_SEC then Inc(Drop) else Break;
  end;
  Dec(FEvCount, Drop);
end;

procedure TQuality.AddEvent(AEnd, ADuration: Double);
begin
  FEvEnd[FEvHead] := AEnd;
  FEvDur[FEvHead] := ADuration;
  FEvHead := (FEvHead + 1) mod Q_MAX_EVENTS;
  if FEvCount < Q_MAX_EVENTS then Inc(FEvCount);
end;

procedure TQuality.Push(ANow: Double; const ADiff: array of Double; AMask, AFenster: Integer);
var
  I: Integer;
  MaxAbs, Thr, Rec: Double;
begin
  if (AMask and 7) = 0 then Exit;
  // Lücke (Pause, Senden, Verbindungsstörung): laufende Störung nicht weiterzählen
  if (FCount > 0) and (ANow - FLastT > Q_GAP_SEC) then
  begin
    FInEvent := False;
    FQuietSince := -1;
  end;
  FLastT := ANow;

  FT[FHead] := ANow;
  for I := 0 to 2 do
    if I <= High(ADiff) then FD[FHead, I] := ADiff[I] else FD[FHead, I] := 0;
  FMask[FHead] := AMask and 7;
  FFen[FHead] := AFenster;
  FHead := (FHead + 1) mod Q_MAX_SAMPLES;
  if FCount < Q_MAX_SAMPLES then Inc(FCount);
  Expire(ANow);

  // Störungs-/Erholungserkennung
  MaxAbs := 0;
  for I := 0 to 2 do
    if ((AMask shr I) and 1) <> 0 then
      MaxAbs := Max(MaxAbs, Abs(ADiff[I]));
  Thr := Max(Q_EVENT_MIN, 3 * AFenster);
  Rec := Max(2, 2 * AFenster);
  if not FInEvent then
  begin
    if MaxAbs > Thr then
    begin
      FInEvent := True;
      FEventStart := ANow;
      FQuietSince := -1;
    end;
  end
  else
  begin
    if MaxAbs <= Rec then
    begin
      if FQuietSince < 0 then FQuietSince := ANow;
      if ANow - FQuietSince >= Q_QUIET_SEC then
      begin
        AddEvent(FQuietSince, FQuietSince - FEventStart);
        FInEvent := False;
        FQuietSince := -1;
      end;
    end
    else
      FQuietSince := -1;
  end;
end;

function TQuality.SampleCount: Integer;
begin
  Result := FCount;
end;

function TQuality.SpanSec: Double;
begin
  if FCount < 2 then Exit(0);
  Result := FT[SampleIndex(FCount - 1)] - FT[SampleIndex(0)];
end;

function TQuality.InWindowPct: Double;
var
  N, K, Idx, Total, Good: Integer;
  Ok: Boolean;
begin
  Total := 0;
  Good := 0;
  for N := 0 to FCount - 1 do
  begin
    Idx := SampleIndex(N);
    Ok := True;
    for K := 0 to 2 do
      if ((FMask[Idx] shr K) and 1) <> 0 then
        if Abs(FD[Idx, K]) > FFen[Idx] then Ok := False;
    Inc(Total);
    if Ok then Inc(Good);
  end;
  if Total = 0 then Exit(0);
  Result := 100.0 * Good / Total;
end;

function TQuality.ChannelPct(ACh: Integer): Double;
var
  N, Idx, Total, Good: Integer;
begin
  Total := 0;
  Good := 0;
  for N := 0 to FCount - 1 do
  begin
    Idx := SampleIndex(N);
    if ((FMask[Idx] shr ACh) and 1) = 0 then Continue;
    Inc(Total);
    if Abs(FD[Idx, ACh]) <= FFen[Idx] then Inc(Good);
  end;
  if Total = 0 then Exit(0);
  Result := 100.0 * Good / Total;
end;

function TQuality.MaxDev: Double;
var
  N, K, Idx: Integer;
begin
  Result := 0;
  for N := 0 to FCount - 1 do
  begin
    Idx := SampleIndex(N);
    for K := 0 to 2 do
      if ((FMask[Idx] shr K) and 1) <> 0 then
        Result := Max(Result, Abs(FD[Idx, K]));
  end;
end;

function TQuality.MeanAbsDev: Double;
var
  N, K, Idx, Cnt: Integer;
  Sum: Double;
begin
  Sum := 0;
  Cnt := 0;
  for N := 0 to FCount - 1 do
  begin
    Idx := SampleIndex(N);
    for K := 0 to 2 do
      if ((FMask[Idx] shr K) and 1) <> 0 then
      begin
        Sum := Sum + Abs(FD[Idx, K]);
        Inc(Cnt);
      end;
  end;
  if Cnt = 0 then Exit(0);
  Result := Sum / Cnt;
end;

function TQuality.EventCount: Integer;
begin
  Result := FEvCount;
end;

function TQuality.AvgRecovery: Double;
var
  I, Idx: Integer;
  Sum: Double;
begin
  if FEvCount = 0 then Exit(-1);
  Sum := 0;
  for I := 0 to FEvCount - 1 do
  begin
    Idx := (FEvHead - FEvCount + I + Q_MAX_EVENTS * 2) mod Q_MAX_EVENTS;
    Sum := Sum + FEvDur[Idx];
  end;
  Result := Sum / FEvCount;
end;

function TQuality.LastRecovery: Double;
begin
  if FEvCount = 0 then Exit(-1);
  Result := FEvDur[(FEvHead - 1 + Q_MAX_EVENTS) mod Q_MAX_EVENTS];
end;

function TQuality.InEvent: Boolean;
begin
  Result := FInEvent;
end;

function TQuality.Summary: string;
var
  Rec, Span: string;
begin
  if FCount < Q_MIN_SAMPLES then
    Exit('Güte: sammle Daten …');
  if FEvCount = 0 then
    Rec := 'keine Störung'
  else
    Rec := Format('Erholung Ø %.0f s (%d Stör.)', [AvgRecovery, FEvCount]);
  if FInEvent then Rec := Rec + ' · Störung läuft';
  if SpanSec < 60 then
    Span := Format('letzte %.0f s', [SpanSec])
  else
    Span := Format('letzte %.0f min', [Min(SpanSec, Q_WINDOW_SEC) / 60.0]);
  Result := Format('Im Fenster %.0f %%  ·  Ø-Abw. %.1f  ·  Max %.0f  ·  %s  ·  %s',
    [InWindowPct, MeanAbsDev, MaxDev, Rec, Span]);
end;

end.
