unit ualign;
// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 JaKSo – siehe LICENSE

{$mode objfpc}{$H+}

// Eigenständiges Formular „Ausrichten" – zeigt alle 6 Kanäle beider
// Steuerungen gleichzeitig mit editierbarem Sollwert. Bewusst ein separates
// TForm (statt eingebetteter Tab), damit es im Lazarus-Designer direkt
// visuell bearbeitet werden kann. Nur sinnvoll nutzbar, wenn beide
// Steuerungen verbunden sind – wird von umain.pas entsprechend ein-/aus-
// geblendet (Button) und bei Bedarf angezeigt (Show, nicht-modal).

interface

uses
  Classes, SysUtils, Forms, Controls, Graphics, Dialogs,
  StdCtrls, ExtCtrls, Spin,
  ucontroller, ulegend;

type
  // Wird ausgelöst, wenn ein Sollwert im Ausrichten-Formular geändert wurde
  // und an die Hardware übertragen werden soll. umain.pas hängt sich hier
  // ein und ruft FFrame[ACtrlIdx].PushToHardware auf (nur dort verfügbar).
  TAlignPushEvent = procedure(ACtrlIdx: Integer; out AError: string) of object;

  { TfrmAusrichten }

  TfrmAusrichten = class(TForm)
    lblTitle: TLabel;
    pnlC0: TPanel;
    pnlC0Hdr: TPanel;
    lblC0Name: TLabel;
    pnlC0Badge: TPanel;
    lblC0BadgeTxt: TLabel;
    lblC0Ist: TLabel;
    lblC0Diff: TLabel;
    pnlC0Sep: TPanel;
    lblC0SollCap: TLabel;
    seC0Soll: TEdit;
    lblC0DigCap: TLabel;
    pbC0Bar: TPaintBox;
    pnlC1: TPanel;
    pnlC1Hdr: TPanel;
    lblC1Name: TLabel;
    pnlC1Badge: TPanel;
    lblC1BadgeTxt: TLabel;
    lblC1Ist: TLabel;
    lblC1Diff: TLabel;
    pnlC1Sep: TPanel;
    lblC1SollCap: TLabel;
    seC1Soll: TEdit;
    lblC1DigCap: TLabel;
    pbC1Bar: TPaintBox;
    pnlC2: TPanel;
    pnlC2Hdr: TPanel;
    lblC2Name: TLabel;
    pnlC2Badge: TPanel;
    lblC2BadgeTxt: TLabel;
    lblC2Ist: TLabel;
    lblC2Diff: TLabel;
    pnlC2Sep: TPanel;
    lblC2SollCap: TLabel;
    seC2Soll: TEdit;
    lblC2DigCap: TLabel;
    pbC2Bar: TPaintBox;
    pnlC3: TPanel;
    pnlC3Hdr: TPanel;
    lblC3Name: TLabel;
    pnlC3Badge: TPanel;
    lblC3BadgeTxt: TLabel;
    lblC3Ist: TLabel;
    lblC3Diff: TLabel;
    pnlC3Sep: TPanel;
    lblC3SollCap: TLabel;
    seC3Soll: TEdit;
    lblC3DigCap: TLabel;
    pbC3Bar: TPaintBox;
    pnlC4: TPanel;
    pnlC4Hdr: TPanel;
    lblC4Name: TLabel;
    pnlC4Badge: TPanel;
    lblC4BadgeTxt: TLabel;
    lblC4Ist: TLabel;
    lblC4Diff: TLabel;
    pnlC4Sep: TPanel;
    lblC4SollCap: TLabel;
    seC4Soll: TEdit;
    lblC4DigCap: TLabel;
    pbC4Bar: TPaintBox;
    pnlC5: TPanel;
    pnlC5Hdr: TPanel;
    lblC5Name: TLabel;
    pnlC5Badge: TPanel;
    lblC5BadgeTxt: TLabel;
    lblC5Ist: TLabel;
    lblC5Diff: TLabel;
    pnlC5Sep: TPanel;
    lblC5SollCap: TLabel;
    seC5Soll: TEdit;
    lblC5DigCap: TLabel;
    pbC5Bar: TPaintBox;
    btnClose: TButton;
    procedure FormCreate(Sender: TObject);
    procedure SollKeyPress(Sender: TObject; var Key: Char);
    procedure SollExit(Sender: TObject);
    procedure BarPaint(Sender: TObject);
    procedure btnCloseClick(Sender: TObject);
  private
    FStep:     Integer;   // Schrittweite der großen -/+ Buttons (Dig)
    FMinusBtn: array[0..5] of TButton;
    FPlusBtn:  array[0..5] of TButton;
    FStepGrp:  TRadioGroup;
    FGrpLbl:   array[0..1] of TLabel;    // Kopfzeile je Steuerung
    FGrpMinus: array[0..1] of TButton;   // alle drei Sollwerte einer Steuerung gemeinsam verstellen
    FGrpPlus:  array[0..1] of TButton;
    FCtrl:     array[0..1] of TControllerUnit;
    FUpdating: Boolean;  // verhindert Rückkopplung beim programmatischen Setzen
    FTyped:    array[0..5] of Boolean;  // Feld wurde vom Benutzer getippt (nur dann wird beim Verlassen gesendet)
    FOnPush:   TAlignPushEvent;

    FBadgePnl: array[0..5] of TPanel;
    FBadgeLbl: array[0..5] of TLabel;
    FNameLbl:  array[0..5] of TLabel;
    FIstLbl:   array[0..5] of TLabel;
    FDiffLbl:  array[0..5] of TLabel;
    FSollSe:   array[0..5] of TEdit;
    FBar:      array[0..5] of TPaintBox;

    function CtrlOf(AIdx: Integer): TControllerUnit;
    procedure StepClick(Sender: TObject);
    procedure StepGroupClick(Sender: TObject);
    procedure BuildStepButtons;
    procedure GroupClick(Sender: TObject);
    procedure ApplySoll(AIdx, AValue: Integer);
    procedure UpdateGroupCaptions;
  public
    procedure SetControllers(A, B: TControllerUnit);
    procedure RefreshDisplay;
    // Alle drei Sollwerte der Steuerung (0|1) um ADelta Dig verschieben und EINMAL senden.
    // Liefert eine Meldung ("OK: ..." bzw. "FEHLER: ..."); auch für die Fernsteuerung.
    function  GroupShift(ACtrlIdx, ADelta: Integer): string;
    property OnPush: TAlignPushEvent read FOnPush write FOnPush;
  end;

var
  frmAusrichten: TfrmAusrichten;

implementation

{$R *.lfm}

procedure TfrmAusrichten.FormCreate(Sender: TObject);
var
  I: Integer;
begin
  // Komponenten-Arrays füllen (Index 0..5 = Stg.1 K1-3, Stg.2 K1-3) – so
  // bleibt der restliche Code generisch (Schleifen statt 6x Kopieren),
  // während die .lfm-Datei trotzdem einzeln benannte, im Designer
  // bearbeitbare Komponenten hat.
  FBadgePnl[0] := pnlC0Badge;    FBadgePnl[1] := pnlC1Badge;    FBadgePnl[2] := pnlC2Badge;
  FBadgePnl[3] := pnlC3Badge;    FBadgePnl[4] := pnlC4Badge;    FBadgePnl[5] := pnlC5Badge;
  FBadgeLbl[0] := lblC0BadgeTxt; FBadgeLbl[1] := lblC1BadgeTxt; FBadgeLbl[2] := lblC2BadgeTxt;
  FBadgeLbl[3] := lblC3BadgeTxt; FBadgeLbl[4] := lblC4BadgeTxt; FBadgeLbl[5] := lblC5BadgeTxt;
  FNameLbl[0]  := lblC0Name;     FNameLbl[1]  := lblC1Name;     FNameLbl[2]  := lblC2Name;
  FNameLbl[3]  := lblC3Name;     FNameLbl[4]  := lblC4Name;     FNameLbl[5]  := lblC5Name;
  FIstLbl[0]   := lblC0Ist;      FIstLbl[1]   := lblC1Ist;      FIstLbl[2]   := lblC2Ist;
  FIstLbl[3]   := lblC3Ist;      FIstLbl[4]   := lblC4Ist;      FIstLbl[5]   := lblC5Ist;
  FDiffLbl[0]  := lblC0Diff;     FDiffLbl[1]  := lblC1Diff;     FDiffLbl[2]  := lblC2Diff;
  FDiffLbl[3]  := lblC3Diff;     FDiffLbl[4]  := lblC4Diff;     FDiffLbl[5]  := lblC5Diff;
  FSollSe[0]   := seC0Soll;      FSollSe[1]   := seC1Soll;      FSollSe[2]   := seC2Soll;
  FSollSe[3]   := seC3Soll;      FSollSe[4]   := seC4Soll;      FSollSe[5]   := seC5Soll;
  for I := 0 to 5 do FSollSe[I].Tag := I;   // Kanalnummer für die Ereignisse
  FBar[0]      := pbC0Bar;       FBar[1]      := pbC1Bar;       FBar[2]      := pbC2Bar;
  FBar[3]      := pbC3Bar;       FBar[4]      := pbC4Bar;       FBar[5]      := pbC5Bar;
  BuildStepButtons;
end;

// Große -/+ Buttons je Kanal und Schrittwahl (1/2/5/10 Dig): werkstatttauglicher als die
// kleinen Pfeile des Zahlenfelds. Werden zur Laufzeit angelegt; jeder Klick ändert den
// Sollwert und sendet wie eine Eingabe im Feld (ApplySoll).
procedure TfrmAusrichten.BuildStepButtons;
var
  I: Integer;
  Card: TWinControl;
  Leg: TPanel;

  function MakeBtn(AParent: TWinControl; const ACaption: string; ALeft, ATag: Integer): TButton;
  begin
    Result := TButton.Create(Self);
    Result.Parent  := AParent;
    Result.SetBounds(ALeft, 96, 54, 38);
    Result.Caption := ACaption;
    Result.Font.Height := -24;
    Result.Font.Style  := [fsBold];
    Result.Tag     := ATag;
    Result.OnClick := @StepClick;
  end;

begin
  FStep := 1;
  for I := 0 to 5 do
  begin
    Card := FSollSe[I].Parent;
    FMinusBtn[I] := MakeBtn(Card, '−', 184, I * 2);
    FPlusBtn[I]  := MakeBtn(Card, '+', 244, I * 2 + 1);
  end;
  FStepGrp := TRadioGroup.Create(Self);
  FStepGrp.Parent     := Self;
  FStepGrp.SetBounds(600, 0, 300, 38);
  FStepGrp.Caption    := 'Schritt (Dig)';
  FStepGrp.Columns    := 4;
  FStepGrp.Items.CommaText := '1,2,5,10';
  FStepGrp.ItemIndex  := 0;
  FStepGrp.OnClick    := @StepGroupClick;

  // Kopfzeile je Steuerung: alle drei Kanäle gemeinsam verstellen (z. B. eine ganze Seite anheben)
  for I := 0 to 1 do
  begin
    FGrpLbl[I] := TLabel.Create(Self);
    FGrpLbl[I].Parent  := Self;
    FGrpLbl[I].SetBounds(8, 46 + I * 210, 420, 24);
    FGrpLbl[I].Caption := Format('Steuerung %d – alle 3 Kanäle gemeinsam verstellen:', [I + 1]);
    FGrpLbl[I].Font.Style  := [fsBold];
    FGrpLbl[I].Font.Height := -15;
    FGrpLbl[I].Layout := tlCenter;
    FGrpMinus[I] := TButton.Create(Self);
    FGrpMinus[I].Parent := Self;
    FGrpMinus[I].SetBounds(440, 40 + I * 210, 120, 34);
    FGrpMinus[I].Font.Style := [fsBold];
    FGrpMinus[I].Font.Height := -16;
    FGrpMinus[I].Tag := I * 2;
    FGrpMinus[I].OnClick := @GroupClick;
    FGrpPlus[I] := TButton.Create(Self);
    FGrpPlus[I].Parent := Self;
    FGrpPlus[I].SetBounds(566, 40 + I * 210, 120, 34);
    FGrpPlus[I].Font.Style := [fsBold];
    FGrpPlus[I].Font.Height := -16;
    FGrpPlus[I].Tag := I * 2 + 1;
    FGrpPlus[I].OnClick := @GroupClick;
  end;
  UpdateGroupCaptions;

  // Legende der Statusfarben unten links
  Leg := TPanel.Create(Self);
  Leg.Parent := Self;
  Leg.SetBounds(8, 480, 700, 20);
  Leg.BevelOuter := bvNone;
  Leg.ParentColor := True;
  BuildStatusLegend(Self, Leg, 0, 0);
end;

// Beschriftung der Gruppen-Buttons zeigt die gewählte Schrittweite
procedure TfrmAusrichten.UpdateGroupCaptions;
var
  I: Integer;
begin
  for I := 0 to 1 do
  begin
    FGrpMinus[I].Caption := Format('alle  −  %d', [FStep]);
    FGrpPlus[I].Caption  := Format('alle  +  %d', [FStep]);
  end;
end;

procedure TfrmAusrichten.GroupClick(Sender: TObject);
var
  Tg: Integer;
  Msg: string;
begin
  Tg := (Sender as TButton).Tag;
  if Tg mod 2 = 0 then
    Msg := GroupShift(Tg div 2, -FStep)
  else
    Msg := GroupShift(Tg div 2, FStep);
  if Copy(Msg, 1, 6) = 'FEHLER' then
    ShowMessage(Msg);
end;

function TfrmAusrichten.GroupShift(ACtrlIdx, ADelta: Integer): string;
var
  C: TControllerUnit;
  K, Lo, Hi, D: Integer;
  Err, Before, After, Msg: string;
begin
  if (ACtrlIdx < 0) or (ACtrlIdx > 1) or (FCtrl[ACtrlIdx] = nil) then
    Exit('FEHLER: Steuerung 0|1 angeben');
  C := FCtrl[ACtrlIdx];
  // Kanäle mit Sollwert-Quelle POTI lassen sich nicht per Software verstellen
  Lo := 100000;
  Hi := -100000;
  for K := 0 to 2 do
    if C.Channels[K].SollSrc = psEEPROM then
    begin
      if C.Channels[K].Soll < Lo then Lo := C.Channels[K].Soll;
      if C.Channels[K].Soll > Hi then Hi := C.Channels[K].Soll;
    end;
  if Hi < Lo then Exit('FEHLER: kein Kanal mit Sollwert aus EEPROM');
  // gemeinsame Verschiebung begrenzen, damit alle Kanäle im Bereich 10..990 bleiben und
  // der Abstand zwischen den Kanälen erhalten bleibt
  D := ADelta;
  if D > 990 - Hi then D := 990 - Hi;
  if D < 10 - Lo then D := 10 - Lo;
  if D = 0 then Exit('FEHLER: Grenze 10..990 Dig erreicht');
  Before := '';
  After  := '';
  FUpdating := True;       // nicht je Kanal senden, sondern nur einmal am Ende
  try
    for K := 0 to 2 do
    begin
      Before := Before + IntToStr(C.Channels[K].Soll) + '/';
      if C.Channels[K].SollSrc = psEEPROM then
      begin
        C.Channels[K].Soll := C.Channels[K].Soll + D;
        FSollSe[ACtrlIdx * 3 + K].Text := IntToStr(C.Channels[K].Soll);
      end;
      After := After + IntToStr(C.Channels[K].Soll) + '/';
    end;
  finally
    FUpdating := False;
  end;
  SetLength(Before, Length(Before) - 1);
  SetLength(After, Length(After) - 1);
  if D > 0 then Msg := '+' + IntToStr(D) else Msg := IntToStr(D);   // Free Pascal kennt kein "%+d"
  Result := Format('OK: Steuerung %d um %s verschoben: %s -> %s', [ACtrlIdx + 1, Msg, Before, After]);
  if C.RealHardware and Assigned(FOnPush) then
  begin
    FOnPush(ACtrlIdx, Err);
    if Err <> '' then Result := 'FEHLER: Senden fehlgeschlagen: ' + Err;
  end;
end;

procedure TfrmAusrichten.StepGroupClick(Sender: TObject);
begin
  if FStepGrp.ItemIndex >= 0 then
    FStep := StrToIntDef(FStepGrp.Items[FStepGrp.ItemIndex], 1);
  UpdateGroupCaptions;
end;

procedure TfrmAusrichten.StepClick(Sender: TObject);
var
  Idx, V: Integer;
begin
  Idx := (Sender as TButton).Tag div 2;
  V := FCtrl[Idx div 3].Channels[Idx mod 3].Soll;
  if (Sender as TButton).Tag mod 2 = 0 then
    V := V - FStep
  else
    V := V + FStep;
  ApplySoll(Idx, V);   // Sollwert setzen, Anzeige aktualisieren und senden
end;

function TfrmAusrichten.CtrlOf(AIdx: Integer): TControllerUnit;
begin
  Result := FCtrl[AIdx div 3];
end;

procedure TfrmAusrichten.SetControllers(A, B: TControllerUnit);
var
  I: Integer;
begin
  FCtrl[0] := A;
  FCtrl[1] := B;
  for I := 0 to 5 do
    FNameLbl[I].Caption := Format('Stg.%d · Kanal %d', [I div 3 + 1, I mod 3 + 1]);
end;

procedure TfrmAusrichten.RefreshDisplay;
var
  I, Ch: Integer;
  Ctrl: TControllerUnit;
  D: Double;
begin
  if (FCtrl[0] = nil) or (FCtrl[1] = nil) then Exit;
  FUpdating := True;
  try
    for I := 0 to 5 do
    begin
      Ctrl := CtrlOf(I);
      Ch   := I mod 3;
      D    := Ctrl.Channels[Ch].Ist - Ctrl.Channels[Ch].Soll;

      FIstLbl[I].Caption := Format('%d Dig', [Round(Ctrl.Channels[Ch].Ist)]);
      if Round(D) >= 0 then
        FDiffLbl[I].Caption := Format('+%d Dig', [Round(D)])
      else
        FDiffLbl[I].Caption := Format('%d Dig', [Round(D)]);
      FDiffLbl[I].Font.Color  := ChStatusColor(Ctrl.Channels[Ch].Status);
      FBadgePnl[I].Color      := ChStatusColor(Ctrl.Channels[Ch].Status);
      FBadgeLbl[I].Caption    := '';   // Chip ohne Beschriftung, Legende unten
      FBadgePnl[I].ShowHint   := True;
      FBadgePnl[I].Hint       := ChStatusText(Ctrl.Channels[Ch].Status);

      // Nur aktualisieren, wenn das Feld nicht gerade fokussiert ist – sonst
      // würde man sich beim Tippen selbst den Cursor wegreißen.
      if not (FSollSe[I].Focused and FTyped[I]) then
        FSollSe[I].Text := IntToStr(Ctrl.Channels[Ch].Soll);

      FBar[I].Invalidate;
    end;
  finally
    FUpdating := False;
  end;
end;

// Sollwert eines Kanals setzen (0..990), Anzeige aktualisieren, bei echter Hardware senden.
// Unverändert = nichts senden (z. B. Verlassen des Felds ohne Änderung).
procedure TfrmAusrichten.ApplySoll(AIdx, AValue: Integer);
var
  CtrlIdx, Ch: Integer;
  Err: string;
begin
  // 0 wäre für die Steuerung „Sollwert vom Potentiometer" – Hardwarebereich 10..990
  if AValue < 10 then AValue := 10;
  if AValue > 990 then AValue := 990;
  CtrlIdx := AIdx div 3;
  Ch      := AIdx mod 3;
  FSollSe[AIdx].Text := IntToStr(AValue);
  FTyped[AIdx] := False;
  if FCtrl[CtrlIdx] = nil then Exit;
  if FCtrl[CtrlIdx].Channels[Ch].Soll = AValue then Exit;
  FCtrl[CtrlIdx].Channels[Ch].Soll := AValue;
  if FCtrl[CtrlIdx].RealHardware and Assigned(FOnPush) then
  begin
    FOnPush(CtrlIdx, Err);
    if Err <> '' then
      ShowMessage(Format('Senden fehlgeschlagen (Steuerung %d): %s', [CtrlIdx + 1, Err]));
  end;
end;

// Direkt tippen geht weiter: nur Ziffern, Enter übernimmt und sendet
procedure TfrmAusrichten.SollKeyPress(Sender: TObject; var Key: Char);
var
  Idx: Integer;
begin
  Idx := (Sender as TEdit).Tag;
  if Key = #13 then
  begin
    Key := #0;
    if FTyped[Idx] then
      ApplySoll(Idx, StrToIntDef((Sender as TEdit).Text, FCtrl[Idx div 3].Channels[Idx mod 3].Soll));
  end
  else if not (Key in ['0'..'9', #8]) then
    Key := #0
  else
    FTyped[Idx] := True;
end;

// Verlassen des Felds übernimmt den getippten Wert ebenfalls
procedure TfrmAusrichten.SollExit(Sender: TObject);
var
  Idx: Integer;
begin
  Idx := (Sender as TEdit).Tag;
  if FCtrl[Idx div 3] = nil then Exit;
  // Ohne eigene Eingabe wird nichts übernommen und nichts gesendet: sonst würde ein Feld, das
  // beim Öffnen noch den Platzhalter „0" zeigt (Fokus lag schon darauf), den Sollwert der
  // Steuerung überschreiben.
  if not FTyped[Idx] then
  begin
    (Sender as TEdit).Text := IntToStr(FCtrl[Idx div 3].Channels[Idx mod 3].Soll);
    Exit;
  end;
  ApplySoll(Idx, StrToIntDef((Sender as TEdit).Text, FCtrl[Idx div 3].Channels[Idx mod 3].Soll));
end;

procedure TfrmAusrichten.BarPaint(Sender: TObject);
var
  PB: TPaintBox;
  C:  TCanvas;
  W, H, Idx, Ch, MrkX: Integer;
  Ctrl: TControllerUnit;
  Diff, Fen, Pos: Double;
begin
  PB := Sender as TPaintBox;
  Idx := -1;
  if PB = pbC0Bar then Idx := 0
  else if PB = pbC1Bar then Idx := 1
  else if PB = pbC2Bar then Idx := 2
  else if PB = pbC3Bar then Idx := 3
  else if PB = pbC4Bar then Idx := 4
  else if PB = pbC5Bar then Idx := 5;
  if Idx < 0 then Exit;

  C := PB.Canvas;
  W := PB.Width;
  H := PB.Height;
  Ctrl := CtrlOf(Idx);
  Ch   := Idx mod 3;

  C.Brush.Color := $00C0C0C0;
  C.Pen.Style   := psClear;
  C.FillRect(0, 0, W, H);

  if not Ctrl.Connected then Exit;

  Fen := Ctrl.Globals.Fenster;
  if Fen < 1 then Fen := 1;
  Diff := Ctrl.Channels[Ch].Ist - Ctrl.Channels[Ch].Soll;

  C.Brush.Color := clStatusOK;
  C.FillRect(Round(W * 0.20), 2, Round(W * 0.80), H - 2);

  C.Pen.Style := psSolid;
  C.Pen.Color := clBlack;
  C.MoveTo(W div 2, 0);
  C.LineTo(W div 2, H);

  Pos := 0.5 + (Diff / Fen) * 0.3;
  if Pos < 0.03 then Pos := 0.03;
  if Pos > 0.97 then Pos := 0.97;
  MrkX := Round(W * Pos);

  C.Brush.Color := ChStatusColor(Ctrl.Channels[Ch].Status);
  C.Pen.Color   := clBlack;
  C.Rectangle(MrkX - 4, 1, MrkX + 5, H - 1);
end;

procedure TfrmAusrichten.btnCloseClick(Sender: TObject);
begin
  Close;
end;

end.
