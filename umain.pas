unit umain;
// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 JaKSo – siehe LICENSE

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes,
  LCLType, Graphics, Controls, Forms, Dialogs,
  StdCtrls, ExtCtrls, ComCtrls, Spin,
  ucontroller, uframe, uautotuner, uremote, ualign, userial, uquality, ulogos, ulastwechsel, uabout;

type
  TfrmMain = class(TForm)
    procedure FormCreate(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
  private
    FBrand:    TPanel;
    FTabBar:   TPanel;
    FTabBtns:  array[0..1] of TPanel;
    FTabLEDs:  array[0..1] of TShape;
    FPageCtrl: TPageControl;
    FStatus:   TStatusBar;
    FTimer:    TTimer;
    FCtrl:     array[0..1] of TControllerUnit;
    FFrame:    array[0..1] of TframeSteuerung;
    FAutoTuner:    TAutoTuner;
    FRemote:       TBilzRemote;
    FTunerBar:     TPanel;
    FLblTunerMsg:  TLabel;
    FLblCoupling:  TLabel;
    FBtnTuneStart: TPanel;    // wie ein Button gestaltet, damit er Silber sein kann
    FImgJakso:     TImage;    // JaKSo-Zeichen rechts in der Kopfzeile
    FLblBy:        TLabel;
    FBtnInfo:      TButton;   // Info und Lizenz
    FBtnAlign:     TPanel;    // öffnet die 6-Kanal-Ansicht "Ausrichten" (neben Auto-Optimierung)
    FBtnLoadRec:   TPanel;    // startet/beendet die Aufzeichnung "Lastwechsel"
    FLoadRec:      TLoadRecorder;
    FBtnExcited:   TButton;
    FBtnTuneStop:  TButton;

    // „Ausrichten": eigenständiges Formular (ualign.pas), zeigt alle 6 Kanäle
    // beider Steuerungen gleichzeitig. Button nur sichtbar/aktiv wenn beide
    // Steuerungen verbunden sind (siehe FCtrl[I].Connected).
    FAlignForm:     TfrmAusrichten;
    FAlignVisible:  Boolean;
    FQualTick:      Integer;   // Timer-Ticks seit dem letzten Eintrag in bilz_quality.log

    procedure BuildUI;
    procedure LogQuality;
    procedure BuildTunerBar;
    procedure HandleAlignPush(ACtrlIdx: Integer; out AError: string);
    procedure OnTimer(Sender: TObject);
    procedure UpdateStatus;
    procedure UpdateTunerUI;
    procedure OnTabClick(Sender: TObject);
    procedure OnAlignClick(Sender: TObject);
    procedure OnLoadRecClick(Sender: TObject);
    procedure ShowLoadRecResult;
    procedure BrandResize(Sender: TObject);
    procedure OnInfoClick(Sender: TObject);
    procedure StyleTabButton(APnl: TPanel; AEnabled: Boolean);
    procedure TabButtonDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    procedure TabButtonUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
    function  TunerRunning: Boolean;
    procedure OnFrameFileChange(Sender: TObject);
    procedure UpdateTabLEDs;
    function  RemoteExtCommand(const ACmd: string; out AMsg: string): Boolean;
    function  RemoteExtStatus(AIdx: Integer): string;
    function  SaveFormShot(const AFileName: string): string;
    procedure RemoteAfterSet(AIdx: Integer);
    procedure UpdateTabLayout;
    procedure SelectTab(Index: Integer);
    procedure OnTuneStartClick(Sender: TObject);
    procedure OnTuneStopClick(Sender: TObject);
    procedure OnExcitedClick(Sender: TObject);
    procedure ShowTunerMsg;
    procedure OnTunerStatus(Sender: TObject);
    procedure OnTunerNeedExcite(Sender: TObject);
    procedure OnTunerDone(Sender: TObject);
    function  TunerApply(CI: Integer; out Err: string): Boolean;
    function  TunerBusy(CI: Integer): Boolean;
  end;

var
  frmMain: TfrmMain;

implementation

{$R *.lfm}

const
  APP_VERSION = '1.0.0';   // bei einer neuen Version auch in VibroAdjust.lpi (Projekteigenschaften) ändern

// ── FormCreate ────────────────────────────────────────────────────────────────

procedure TfrmMain.FormCreate(Sender: TObject);
begin
  Randomize;
  BuildUI;
  FTimer.Enabled := True;
end;

// ── FormDestroy ───────────────────────────────────────────────────────────────

procedure TfrmMain.FormDestroy(Sender: TObject);
begin
  FTimer.Enabled := False;
  FRemote.Free;
  FLoadRec.Free;
  FAutoTuner.Free;
  FCtrl[0].Free;
  FCtrl[1].Free;
end;

// ── BuildUI ───────────────────────────────────────────────────────────────────

procedure TfrmMain.BuildUI;
var
  I:       Integer;
  LblMain: TLabel;
  LblSub:  TLabel;
  LblBy:   TLabel;
  ImgLogo, ImgJakso: TImage;
  Tab:     TTabSheet;
begin
  Constraints.MinWidth  := 900;
  Constraints.MinHeight := 640;

  // ─ Kopfzeile (oben, Markenblau): Programmzeichen, Name, Zeichen von JaKSo ─
  FBrand            := TPanel.Create(Self);
  FBrand.Parent     := Self;
  FBrand.Align      := alTop;
  FBrand.Height     := 52;
  FBrand.BevelOuter := bvNone;
  FBrand.Color      := clBrandBlue;

  ImgLogo := TImage.Create(Self);
  ImgLogo.Parent := FBrand;
  ImgLogo.SetBounds(12, 6, 40, 40);
  LoadLogo(ImgLogo, 0);

  LblMain            := TLabel.Create(Self);
  LblMain.Parent     := FBrand;
  LblMain.Caption    := 'VibroAdjust';
  LblMain.Font.Style := [fsBold];
  LblMain.Font.Size  := 17;
  LblMain.Font.Color := clWhite;
  LblMain.AutoSize   := True;
  LblMain.Left       := 62;
  LblMain.Top        := 4;

  LblSub            := TLabel.Create(Self);
  LblSub.Parent     := FBrand;
  LblSub.Caption    := 'JUSTAGE  ·  BEOBACHTUNG  ·  OPTIMIERUNG';
  LblSub.Font.Size  := 8;
  LblSub.Font.Color := TColor($C8C0A8);
  LblSub.AutoSize   := True;
  LblSub.Left       := 64;
  LblSub.Top        := 32;

  // JaKSo-Zeichen rechts, mit kleinem Namen davor (bleibt beim Vergrößern am rechten Rand)
  ImgJakso := TImage.Create(Self);
  ImgJakso.Parent  := FBrand;
  ImgJakso.SetBounds(FBrand.Width - 48, 10, 32, 32);
  FImgJakso := ImgJakso;
  LoadLogo(ImgJakso, 1);

  LblBy := TLabel.Create(Self);
  LblBy.Parent     := FBrand;
  LblBy.AutoSize   := False;
  LblBy.SetBounds(FBrand.Width - 48 - 64, 18, 56, 16);
  LblBy.Alignment  := taRightJustify;
  FLblBy := LblBy;
  FBrand.OnResize  := @BrandResize;   // rechts bündig halten (kein Anker: der Streifen ist beim Anlegen noch schmal)
  LblBy.Caption    := 'JaKSo';
  LblBy.Font.Size  := 9;
  LblBy.Font.Style := [fsItalic];
  LblBy.Font.Color := TColor($C8C0A8);

  FBtnInfo         := TButton.Create(Self);
  FBtnInfo.Parent  := FBrand;
  FBtnInfo.Caption := 'Info / Lizenz';
  FBtnInfo.SetBounds(FBrand.Width - 48 - 64 - 108, 13, 100, 26);
  FBtnInfo.OnClick := @OnInfoClick;

  // ─ Status-Leiste (unten) ─
  FStatus             := TStatusBar.Create(Self);
  FStatus.Parent      := Self;
  FStatus.Align       := alBottom;
  FStatus.SimplePanel := False;
  with FStatus.Panels.Add do begin Width := 320; Text := 'Steuerung 1: nicht verbunden'; end;
  with FStatus.Panels.Add do begin Width := 320; Text := 'Steuerung 2: nicht verbunden'; end;
  with FStatus.Panels.Add do begin Width := 0;   Text := 'VibroAdjust · v' + APP_VERSION; end;

  // ─ Farbige Tab-Leiste (unter dem Markenstreifen) ─
  FTabBar            := TPanel.Create(Self);
  FTabBar.Parent     := Self;
  FTabBar.Align      := alTop;
  FTabBar.Height     := 32;
  FTabBar.BevelOuter := bvNone;
  FTabBar.Color      := TColor($2A1A10);

  for I := 0 to 1 do
  begin
    FTabBtns[I]            := TPanel.Create(Self);
    FTabBtns[I].Parent     := FTabBar;
    FTabBtns[I].Top        := 1;
    FTabBtns[I].Height     := 30;
    FTabBtns[I].Width      := 160;
    FTabBtns[I].Left       := 4 + I * 164;
    FTabBtns[I].BevelOuter := bvNone;
    FTabBtns[I].Caption    := Format('Steuerung  %d', [I + 1]);
    FTabBtns[I].Font.Style := [fsBold];
    FTabBtns[I].Cursor     := crHandPoint;
    FTabBtns[I].Tag        := I;
    FTabBtns[I].OnClick    := @OnTabClick;

    FTabLEDs[I]             := TShape.Create(Self);
    FTabLEDs[I].Parent      := FTabBtns[I];
    FTabLEDs[I].Shape       := stCircle;
    FTabLEDs[I].Width       := 10;
    FTabLEDs[I].Height      := 10;
    FTabLEDs[I].Left        := 8;
    FTabLEDs[I].Top         := 10;
    FTabLEDs[I].Pen.Color   := TColor($1A1A1A);
    FTabLEDs[I].Brush.Color := TColor($1A1A1A);
  end;

  // „Ausrichten" ist kein Tab mehr, sondern ein Button neben „Auto-Optimierung"
  // (siehe BuildTunerBar) – aktiv, sobald beide Steuerungen verbunden sind.
  FAlignVisible := False;

  // ─ Tuner-Leiste (zwischen Tab-Leiste und Inhalt, zunächst versteckt) ─
  BuildTunerBar;

  // ─ Tab-Steuerung (füllt den Rest, Tabs ausgeblendet) ─
  FPageCtrl          := TPageControl.Create(Self);
  FPageCtrl.Parent   := Self;
  FPageCtrl.Align    := alClient;
  FPageCtrl.ShowTabs := False;

  // ─ Controller und Frames für Steuerung 1 + 2 ─
  for I := 0 to 1 do
  begin
    FCtrl[I] := TControllerUnit.Create;

    Tab         := FPageCtrl.AddTabSheet;
    Tab.Caption := Format('Steuerung  %d', [I + 1]);

    FFrame[I]        := TframeSteuerung.Create(Tab);
    FFrame[I].Parent := Tab;
    FFrame[I].Align  := alClient;
    FFrame[I].SetController(FCtrl[I], I);
    FFrame[I].OnLoadedFileChange := @OnFrameFileChange;
  end;

  // ─ „Ausrichten"-Formular: alle 6 Kanäle beider Steuerungen (eigenständiges
  // Formular, siehe ualign.pas – im Lazarus-Designer direkt bearbeitbar) ─
  FAlignForm := TfrmAusrichten.Create(Self);
  FAlignForm.SetControllers(FCtrl[0], FCtrl[1]);
  FAlignForm.OnPush := @HandleAlignPush;

  // ─ Auto-Tuner ─
  FAutoTuner := TAutoTuner.Create;
  FAutoTuner.SetControllers(FCtrl[0], FCtrl[1]);
  FAutoTuner.OnStatus     := @OnTunerStatus;
  FAutoTuner.OnNeedExcite := @OnTunerNeedExcite;
  FAutoTuner.OnDone       := @OnTunerDone;
  FLoadRec := TLoadRecorder.Create(ExtractFilePath(ParamStr(0)) + 'bilz_lastwechsel.log');
  FLoadRec.SetControllers(FCtrl[0], FCtrl[1]);
  FAutoTuner.OnApply      := @TunerApply;
  FAutoTuner.OnBusy       := @TunerBusy;

  // ─ Remote-Interface (Statusdatei + Befehlsdatei, im Programmverzeichnis) ─
  FRemote := TBilzRemote.Create(
    ExtractFilePath(ParamStr(0)) + 'bilz_status.txt',
    ExtractFilePath(ParamStr(0)) + 'bilz_cmd.txt',
    ExtractFilePath(ParamStr(0)) + 'bilz_result.txt');
  FRemote.SetControllers(FCtrl[0], FCtrl[1]);
  FRemote.SetTuner(FAutoTuner);
  FRemote.OnExtCommand := @RemoteExtCommand;
  FRemote.OnExtStatus  := @RemoteExtStatus;
  FRemote.OnAfterSet   := @RemoteAfterSet;

  // ─ Simulations-Timer (500 ms) ─
  FTimer          := TTimer.Create(Self);
  FTimer.Interval := 500;
  FTimer.Enabled  := False;
  FTimer.OnTimer  := @OnTimer;

  SelectTab(0);
end;

// ── Ausrichten-Formular: Push-Callback für ualign.pas ────────────────────────

procedure TfrmMain.HandleAlignPush(ACtrlIdx: Integer; out AError: string);
begin
  FFrame[ACtrlIdx].PushToHardware(AError);
  FFrame[ACtrlIdx].SyncCtrlToUI;
end;

// ── Timer-Tick: Simulation + UI-Refresh ──────────────────────────────────────

procedure TfrmMain.OnTimer(Sender: TObject);
var
  I, Vis: Integer;
begin
  // Beide Regler aktualisieren – TimerTick entscheidet je Steuerung, ob echte
  // Hardware (Live-Polling per Serial) oder Simulation aktiv ist.
  for I := 0 to 1 do
    FFrame[I].TimerTick;

  // Lastwechsel-Aufzeichnung: ein Takt pro Tick; endet von selbst, wenn das Ereignis vorbei ist
  FLoadRec.Tick;
  if FLoadRec.Finished then ShowLoadRecResult;
  // Auto-Tuner Schritt (nach Step, damit aktuelle Ist-Werte sichtbar)
  FAutoTuner.Tick;
  // Balken weg, sobald der Tuner nicht mehr läuft – auch wenn er per Befehl
  // (Fernsteuerung) gestoppt wurde und nicht über den Stop-Button
  if (FAutoTuner.Phase = tpIdle) and FTunerBar.Visible then
    FTunerBar.Visible := False;
  if FAutoTuner.Phase <> tpIdle then
  begin
    FFrame[FAutoTuner.ActiveCtrl].SyncCtrlToUI;
    ShowTunerMsg;
    if FAutoTuner.CtrlCount = 2 then
      FLblCoupling.Caption := Format('Kopplung Stg. 1↔2: %d%%',
        [Round(FAutoTuner.CouplingIdx * 100)]);
  end;

  // Alle Frames aktualisieren (Status-Farben, Istwert, Diff-Labels)
  for I := 0 to 1 do
    FFrame[I].RefreshDisplay;

  // Gütekennzahlen alle 60 s in bilz_quality.log (für Vorher/Nachher-Vergleiche)
  Inc(FQualTick);
  if FQualTick >= 120 then
  begin
    FQualTick := 0;
    LogQuality;
  end;

  // Trend nur für den sichtbaren Tab zeichnen
  Vis := FPageCtrl.ActivePageIndex;
  if (Vis >= 0) and (Vis <= 1) then
    FFrame[Vis].UpdateTrend;

  // „Ausrichten"-Button nur anzeigen, wenn beide Steuerungen verbunden sind
  FAlignVisible       := FCtrl[0].Connected and FCtrl[1].Connected;
  StyleTabButton(FBtnAlign, FAlignVisible);
  StyleTabButton(FBtnTuneStart, (FCtrl[0].Connected or FCtrl[1].Connected) and (not TunerRunning));
  StyleTabButton(FBtnLoadRec, FCtrl[0].Connected or FCtrl[1].Connected);
  if FLoadRec.Active then
    FBtnLoadRec.Caption := Format('Aufnahme %d s …', [FLoadRec.Ticks div 2])
  else
    FBtnLoadRec.Caption := 'Lastwechsel';
  if FAlignForm.Visible then
    FAlignForm.RefreshDisplay;

  UpdateTabLEDs;
  UpdateStatus;
  try FRemote.WriteStatus;  except end;
  try FRemote.CheckCommand; except end;
end;

// ── Status-Leiste aktualisieren ───────────────────────────────────────────────

procedure TfrmMain.UpdateStatus;

  function PText(U: TControllerUnit; N: Integer): string;
  begin
    if not U.Connected then
      Result := Format('Steuerung %d: nicht verbunden', [N])
    else if U.RealHardware and not U.CommOk then
      Result := Format('Steuerung %d: %s  –  keine Antwort', [N, U.ComPort])
    else if U.Running then
      Result := Format('Steuerung %d: %s  –  läuft', [N, U.ComPort])
    else
      Result := Format('Steuerung %d: %s  –  bereit', [N, U.ComPort]);
  end;

begin
  FStatus.Panels[0].Text := PText(FCtrl[0], 1);
  FStatus.Panels[1].Text := PText(FCtrl[1], 2);
end;

// ── Fernsteuerung: erweiterte Befehle ─────────────────────────────────────────

function TfrmMain.RemoteExtStatus(AIdx: Integer): string;
begin
  Result := FFrame[AIdx].RemoteStatusLines;
end;

procedure TfrmMain.RemoteAfterSet(AIdx: Integer);
begin
  FFrame[AIdx].SyncCtrlToUI;
end;

// Speichert das Fenster (gezeichnet vom Programm selbst) als PNG.
function TfrmMain.SaveFormShot(const AFileName: string): string;
var
  Bmp: TBitmap;
  Png: TPortableNetworkGraphic;
begin
  if AFileName = '' then Exit('FEHLER: Pfad angeben');
  Application.ProcessMessages;
  Bmp := GetFormImage;
  try
    Png := TPortableNetworkGraphic.Create;
    try
      Png.Assign(Bmp);
      Png.SaveToFile(AFileName);
    finally
      Png.Free;
    end;
  finally
    Bmp.Free;
  end;
  Result := Format('OK: %s (%d x %d)', [AFileName, Width, Height]);
end;

// Die Befehlszeile kommt NICHT kleingeschrieben an (Dateipfade!).
function TfrmMain.RemoteExtCommand(const ACmd: string; out AMsg: string): Boolean;
var
  Verb, Arg1, Rest, Arg3: string;
  P, Idx: Integer;
  PortList: TStringList;

  // schneidet das erste Wort von S ab und liefert es
  function TakeWord(var S: string): string;
  var
    K: Integer;
  begin
    S := Trim(S);
    K := Pos(' ', S);
    if K = 0 then begin Result := S; S := ''; end
    else begin Result := Copy(S, 1, K - 1); S := Trim(Copy(S, K + 1, MaxInt)); end;
  end;

begin
  Result := False;
  AMsg := '';
  Arg3 := '';
  Rest := ACmd;
  Verb := LowerCase(TakeWord(Rest));

  if Verb = 'ports' then
  begin
    PortList := TStringList.Create;
    try
      GetAvailablePorts(PortList);
      if PortList.Count = 0 then AMsg := 'OK: (keine)'
      else AMsg := 'OK: ' + PortList.CommaText;
    finally
      PortList.Free;
    end;
    Exit(True);
  end;

  // Fenster: Bild des Fensters speichern, Größe setzen (für Fernprüfung der Oberfläche)
  if Verb = 'aligngroup' then
  begin
    Arg1 := TakeWord(Rest);
    if TryStrToInt(Arg1, P) and TryStrToInt(Trim(Rest), Idx) and (P >= 1) and (P <= 2) then
      AMsg := FAlignForm.GroupShift(P - 1, Idx)
    else
      AMsg := 'FEHLER: aligngroup <stg 1|2> <delta>';
    Exit(True);
  end;
  if Verb = 'screenshot' then
  begin
    AMsg := SaveFormShot(Trim(Rest));
    Exit(True);
  end;
  if Verb = 'size' then
  begin
    Arg1 := TakeWord(Rest);
    if TryStrToInt(Arg1, P) and TryStrToInt(Trim(Rest), Idx) and (P >= 200) and (Idx >= 200) then
    begin
      WindowState := wsNormal;
      SetBounds(Left, Top, P, Idx);
      Application.ProcessMessages;
      AMsg := Format('OK: Fenstergröße %d x %d', [Width, Height]);
    end
    else
      AMsg := 'FEHLER: size <breite> <hoehe>';
    Exit(True);
  end;
  if (Verb = 'maximize') or (Verb = 'restore') then
  begin
    if Verb = 'maximize' then WindowState := wsMaximized else WindowState := wsNormal;
    Application.ProcessMessages;
    AMsg := Format('OK: Fenster %d x %d', [Width, Height]);
    Exit(True);
  end;

  if (Verb <> 'hwconnect') and (Verb <> 'hwdisconnect') and (Verb <> 'read') and
     (Verb <> 'guiconnect') and (Verb <> 'guicancel') and
     (Verb <> 'send') and (Verb <> 'load') and (Verb <> 'save') and
     (Verb <> 'setg') and (Verb <> 'reset') and (Verb <> 'disconnect') then Exit;

  // setg <name> <stg> <wert>: der Name steht vor der Steuerungsnummer
  if Verb = 'setg' then
  begin
    Arg3 := LowerCase(TakeWord(Rest));
    Arg1 := TakeWord(Rest);
  end
  else
    Arg1 := TakeWord(Rest);

  if not TryStrToInt(Arg1, P) or (P < 1) or (P > 2) then
  begin
    AMsg := 'FEHLER: Steuerung 1 oder 2 angeben';
    Exit(True);
  end;
  Idx := P - 1;

  // reset: nur bei echter Hardware hier, sonst läuft die Simulation in uremote
  if (Verb = 'reset') and not FCtrl[Idx].RealHardware then Exit;
  // disconnect: bei echter Hardware muss auch der COM-Port geschlossen werden,
  // sonst bleibt er für andere Programme gesperrt (Simulation läuft in uremote)
  if (Verb = 'disconnect') and not FCtrl[Idx].RealHardware then Exit;

  if (Verb = 'guiconnect') then AMsg := FFrame[Idx].RemoteGuiConnect(UpperCase(Trim(Rest)))
  else if Verb = 'guicancel' then AMsg := FFrame[Idx].RemoteGuiCancel
  else if (Verb = 'hwconnect') then AMsg := FFrame[Idx].RemoteConnect(UpperCase(Trim(Rest)))
  else if (Verb = 'hwdisconnect') or (Verb = 'disconnect') then AMsg := FFrame[Idx].RemoteDisconnect
  else if Verb = 'read' then AMsg := FFrame[Idx].RemoteRead
  else if Verb = 'send' then AMsg := FFrame[Idx].RemoteSend
  else if Verb = 'reset' then AMsg := FFrame[Idx].RemoteReset
  else if Verb = 'load' then AMsg := FFrame[Idx].RemoteLoad(Trim(Rest))
  else if Verb = 'save' then AMsg := FFrame[Idx].RemoteSave(Trim(Rest))
  else if Verb = 'setg' then AMsg := FFrame[Idx].RemoteSetGlobal(Arg3, LowerCase(Trim(Rest)));
  Result := True;
end;

// Schreibt je laufender Steuerung eine Zeile mit den Gütekennzahlen der letzten
// 5 Minuten und den aktuellen Einstellungen. Semikolon-getrennt, Dezimalpunkt.
procedure TfrmMain.LogQuality;
var
  I: Integer;
  F: TextFile;
  FName, Line: string;
  FS: TFormatSettings;
  Q: TQuality;
  U: TControllerUnit;
begin
  FS := DefaultFormatSettings;
  FS.DecimalSeparator := '.';
  FName := ExtractFilePath(ParamStr(0)) + 'bilz_quality.log';
  for I := 0 to 1 do
  begin
    U := FCtrl[I];
    Q := U.Quality;
    if (not U.Connected) or (not U.Running) or (Q.SampleCount < Q_MIN_SAMPLES) then Continue;
    try
      AssignFile(F, FName);
      if FileExists(FName) then Append(F) else
      begin
        Rewrite(F);
        WriteLn(F, 'Zeit;Stg;Port;DitherHz;DitherMA;Kp1;Kp2;Kp3;Tn1;Tn2;Tn3;Fenster;' +
          'Proben;ImFenster%;K1%;K2%;K3%;MittlAbw;Max;Stoerungen;ErholungAvg_s;ErholungLetzte_s');
      end;
      Line := Format('%s;%d;%s;%d;%d;%.2f;%.2f;%.2f;%.2f;%.2f;%.2f;%d;%d;%.1f;%.1f;%.1f;%.1f;%.2f;%.0f;%d;%.1f;%.1f',
        [FormatDateTime('yyyy-mm-dd hh:nn:ss', Now), I + 1, U.ComPort,
         U.Globals.DitherFreq, U.Globals.DitherStrom,
         U.Channels[0].Kp, U.Channels[1].Kp, U.Channels[2].Kp,
         U.Channels[0].Tn, U.Channels[1].Tn, U.Channels[2].Tn,
         U.Globals.Fenster, Q.SampleCount, Q.InWindowPct,
         Q.ChannelPct(0), Q.ChannelPct(1), Q.ChannelPct(2),
         Q.MeanAbsDev, Q.MaxDev, Q.EventCount, Q.AvgRecovery, Q.LastRecovery], FS);
      WriteLn(F, Line);
      CloseFile(F);
    except
      // Log darf den Betrieb nie stören
    end;
  end;
end;

// ── Tab-Titel mit Dateiname ───────────────────────────────────────────────────

procedure TfrmMain.OnFrameFileChange(Sender: TObject);
begin
  UpdateTabLayout;
end;

// Tab-Titel "Steuerung 1" bzw. "Steuerung 1  ·  datei.blz" setzen und die
// Tabs entsprechend ihrer Textbreite nebeneinander anordnen.
procedure TfrmMain.UpdateTabLayout;
var
  I, X, W: Integer;
  Titel: string;
begin
  X := 4;
  for I := 0 to 1 do
  begin
    Titel := Format('Steuerung  %d', [I + 1]);
    if FFrame[I].LoadedFile <> '' then
      Titel := Titel + '  ·  ' + FFrame[I].LoadedFile;
    FTabBtns[I].Caption := Titel;
    FTabBtns[I].Canvas.Font.Assign(FTabBtns[I].Font);
    W := FTabBtns[I].Canvas.TextWidth(Titel) + 44;  // Platz für die LED links
    if W < 160 then W := 160;
    if W > 360 then W := 360;
    FTabBtns[I].Width := W;
    FTabBtns[I].Left  := X;
    Inc(X, W + 4);
  end;
end;

// ── Tab-Umschaltung ───────────────────────────────────────────────────────────

procedure TfrmMain.OnTabClick(Sender: TObject);
begin
  SelectTab((Sender as TPanel).Tag);
end;

// „Lastwechsel": Aufzeichnung starten bzw. von Hand beenden; die Auswertung steht danach in einem
// Hinweisfenster und in bilz_lastwechsel.log
procedure TfrmMain.OnLoadRecClick(Sender: TObject);
begin
  if not FBtnLoadRec.Enabled then Exit;
  if FLoadRec.Active then
  begin
    FLoadRec.Stop;
    ShowLoadRecResult;
  end
  else
    FLoadRec.Start;   // ab jetzt 5 s ruhig lassen, dann die Maschine verfahren
end;

procedure TfrmMain.ShowLoadRecResult;
var
  Txt: string;
begin
  Txt := FLoadRec.TakeResult;
  if Txt = '' then Exit;
  Application.MessageBox(PChar(Txt + LineEnding + LineEnding + '(auch in bilz_lastwechsel.log gespeichert)'),
    'Lastwechsel – Ergebnis', MB_OK or MB_ICONINFORMATION);
end;

// Kopfzeile: JaKSo-Zeichen und Name bleiben am rechten Rand
procedure TfrmMain.BrandResize(Sender: TObject);
begin
  if FImgJakso = nil then Exit;
  FImgJakso.Left := FBrand.ClientWidth - 48;
  FLblBy.Left    := FBrand.ClientWidth - 48 - 64;
  FBtnInfo.Left  := FBrand.ClientWidth - 48 - 64 - 108;
end;

procedure TfrmMain.OnInfoClick(Sender: TObject);
begin
  ShowAbout(APP_VERSION);
end;

// „Ausrichten": eigenständiges Formular (ualign.pas) mit allen 6 Kanälen beider Steuerungen
procedure TfrmMain.OnAlignClick(Sender: TObject);
begin
  if not FAlignVisible then Exit;
  FAlignForm.RefreshDisplay;   // Felder vor dem Anzeigen aus den Steuerungen füllen (nicht den Platzhalter „0")
  FAlignForm.Show;
  FAlignForm.BringToFront;
end;

// Die LED im Tab zeigt NUR die Verbindung (grün = Steuerung verbunden), nicht den aktiven Tab.
procedure TfrmMain.UpdateTabLEDs;
var
  I: Integer;
begin
  for I := 0 to 1 do
    if FCtrl[I].Connected and not (FCtrl[I].RealHardware and not FCtrl[I].CommOk) then
    begin
      FTabLEDs[I].Brush.Color := TColor($00DD00);
      FTabLEDs[I].Pen.Color   := TColor($007700);
    end
    else if FCtrl[I].Connected then
    begin
      FTabLEDs[I].Brush.Color := TColor($0000DD);  // Port offen, Hardware antwortet nicht
      FTabLEDs[I].Pen.Color   := TColor($000077);
    end
    else
    begin
      FTabLEDs[I].Brush.Color := TColor($1A1A1A);
      FTabLEDs[I].Pen.Color   := TColor($2A2A2A);
    end;
end;

procedure TfrmMain.SelectTab(Index: Integer);
var
  I: Integer;
begin
  FPageCtrl.ActivePageIndex := Index;

  for I := 0 to 1 do
  begin
    if I = Index then
    begin
      FTabBtns[I].Color       := clBrandBlue;
      FTabBtns[I].Font.Color  := clWhite;
    end
    else
    begin
      FTabBtns[I].Color       := TColor($5A4838);
      FTabBtns[I].Font.Color  := TColor($EBE5DE);
    end;
  end;
  UpdateTabLEDs;
end;

// ── BuildTunerBar ─────────────────────────────────────────────────────────────

procedure TfrmMain.BuildTunerBar;
begin
  // Button in der Tab-Leiste (alRight → immer am rechten Rand, unabhängig von Formbreite)
  FBtnTuneStart            := TPanel.Create(Self);
  FBtnTuneStart.Parent     := FTabBar;
  FBtnTuneStart.Caption    := 'Auto-Optimierung';
  FBtnTuneStart.Height     := 30;
  FBtnTuneStart.Width      := 138;
  FBtnTuneStart.Top        := 1;
  FBtnTuneStart.Align      := alRight;
  FBtnTuneStart.Font.Style := [fsBold];
  FBtnTuneStart.ShowHint   := True;
  FBtnTuneStart.Hint       := 'Stellt Kp und Tn der verbundenen Steuerung(en) automatisch ein (aktiv, sobald eine Steuerung verbunden ist)';
  FBtnTuneStart.OnClick    := @OnTuneStartClick;
  FBtnTuneStart.OnMouseDown := @TabButtonDown;
  FBtnTuneStart.OnMouseUp   := @TabButtonUp;
  StyleTabButton(FBtnTuneStart, False);

  // „Ausrichten" links neben „Auto-Optimierung" (alRight, danach angelegt = weiter links)
  FBtnAlign                := TPanel.Create(Self);
  FBtnAlign.Parent         := FTabBar;
  FBtnAlign.Caption        := 'Ausrichten';
  FBtnAlign.Height         := 30;
  FBtnAlign.Width          := 108;
  FBtnAlign.Top            := 1;
  FBtnAlign.Align          := alRight;
  FBtnAlign.BorderSpacing.Right := 6;
  FBtnAlign.Font.Style     := [fsBold];
  FBtnAlign.ShowHint       := True;
  FBtnAlign.Hint           := 'Alle 6 Kanäle beider Steuerungen gemeinsam (aktiv, wenn beide verbunden sind)';
  FBtnAlign.OnClick        := @OnAlignClick;
  FBtnAlign.OnMouseDown    := @TabButtonDown;
  FBtnAlign.OnMouseUp      := @TabButtonUp;
  StyleTabButton(FBtnAlign, False);

  FBtnLoadRec                := TPanel.Create(Self);
  FBtnLoadRec.Parent         := FTabBar;
  FBtnLoadRec.Caption        := 'Lastwechsel';
  FBtnLoadRec.Height         := 30;
  FBtnLoadRec.Width          := 112;
  FBtnLoadRec.Top            := 1;
  FBtnLoadRec.Align          := alRight;
  FBtnLoadRec.BorderSpacing.Right := 6;
  FBtnLoadRec.Font.Style     := [fsBold];
  FBtnLoadRec.ShowHint       := True;
  FBtnLoadRec.Hint           := 'Zeichnet auf, wie die Kanäle auf ein Verfahren der Maschine reagieren (Spitze, Dauer bis zurück im Band, Nachschwingen). Erneut klicken beendet die Aufzeichnung.';
  FBtnLoadRec.OnClick        := @OnLoadRecClick;
  FBtnLoadRec.OnMouseDown    := @TabButtonDown;
  FBtnLoadRec.OnMouseUp      := @TabButtonUp;
  StyleTabButton(FBtnLoadRec, False);

  FTunerBar            := TPanel.Create(Self);
  FTunerBar.Parent     := Self;
  FTunerBar.Align      := alTop;
  FTunerBar.Height     := 52;
  FTunerBar.BevelOuter := bvNone;
  FTunerBar.Color      := TColor($1A2A40);
  FTunerBar.Visible    := False;

  FLblTunerMsg            := TLabel.Create(Self);
  FLblTunerMsg.Parent     := FTunerBar;
  FLblTunerMsg.Left       := 10;
  FLblTunerMsg.Top        := 8;
  FLblTunerMsg.Width      := 520;
  FLblTunerMsg.Height     := 18;
  FLblTunerMsg.AutoSize   := False;
  FLblTunerMsg.Font.Color := clWhite;
  FLblTunerMsg.Font.Style := [fsBold];
  FLblTunerMsg.Caption    := '';

  FLblCoupling            := TLabel.Create(Self);
  FLblCoupling.Parent     := FTunerBar;
  FLblCoupling.Left       := 10;
  FLblCoupling.Top        := 30;
  FLblCoupling.Width      := 300;
  FLblCoupling.Height     := 14;
  FLblCoupling.AutoSize   := False;
  FLblCoupling.Font.Color := TColor($A0B8D0);
  FLblCoupling.Font.Size  := 7;
  FLblCoupling.Caption    := '';

  FBtnExcited             := TButton.Create(Self);
  FBtnExcited.Parent      := FTunerBar;
  FBtnExcited.Caption     := 'Ausgelenkt!';
  FBtnExcited.Width       := 110;
  FBtnExcited.Visible     := False;
  FBtnExcited.OnClick     := @OnExcitedClick;

  FBtnTuneStop            := TButton.Create(Self);
  FBtnTuneStop.Parent     := FTunerBar;
  FBtnTuneStop.Caption    := 'Stop';
  FBtnTuneStop.Width      := 110;
  FBtnTuneStop.Font.Style := [fsBold];
  FBtnTuneStop.OnClick    := @OnTuneStopClick;

  // Am rechten Rand ausrichten (feste Left-Werte rutschten bei anderer Balkenbreite
  // aus dem sichtbaren Bereich). Stop ganz rechts, "Ausgelenkt!" links daneben.
  FBtnTuneStop.Caption := 'Tuner abbrechen';
  FBtnTuneStop.Width   := 130;
  FBtnTuneStop.Align   := alRight;
  FBtnTuneStop.BorderSpacing.Around := 12;
  FBtnExcited.Align    := alRight;
  FBtnExcited.BorderSpacing.Around := 12;
end;

// ── Auto-Tune Callbacks ───────────────────────────────────────────────────────

// Statusmeldung des Tuners anzeigen: Das Feld reicht bis zu den Knöpfen rechts, damit der Text nicht abgekürzt wird
procedure TfrmMain.ShowTunerMsg;
var
  W: Integer;
begin
  W := FTunerBar.ClientWidth - FLblTunerMsg.Left - 20;
  if FBtnTuneStop.Visible then W := W - (FBtnTuneStop.Width + 24);
  if FBtnExcited.Visible then W := W - (FBtnExcited.Width + 24);
  if W < 200 then W := 200;
  FLblTunerMsg.Width   := W;
  FLblTunerMsg.Caption := FAutoTuner.StatusMsg;
  FLblTunerMsg.Hint     := FAutoTuner.StatusMsg;   // bei sehr schmalem Fenster steht der volle Text im Hinweis
  FLblTunerMsg.ShowHint := True;
end;

procedure TfrmMain.OnTunerStatus(Sender: TObject);
begin
  // Knopf nur solange der Tuner auf die Auslenkung wartet (erkennt er sie selbst, verschwindet er)
  FBtnExcited.Visible  := FAutoTuner.Phase = tpWaitExcitation;
  ShowTunerMsg;
  // Nach Ende des Laufs stellt der Knopf nichts mehr zurück, er schließt nur die Leiste
  if FAutoTuner.Phase in [tpDone, tpFailed] then
    FBtnTuneStop.Caption := 'Schließen'
  else
    FBtnTuneStop.Caption := 'Tuner abbrechen';
end;

procedure TfrmMain.OnTunerNeedExcite(Sender: TObject);
begin
  FBtnExcited.Visible  := True;
  ShowTunerMsg;
end;

procedure TfrmMain.OnTunerDone(Sender: TObject);
var I: Integer;
begin
  ShowTunerMsg;
  for I := 0 to 1 do
    FFrame[I].SyncCtrlToUI;
end;

// Auto-Tuner → Anlage: geänderte Kp/Tn senden (bei Simulation gibt es nichts zu senden)
function TfrmMain.TunerApply(CI: Integer; out Err: string): Boolean;
begin
  Err := '';
  if not FCtrl[CI].RealHardware then Exit(True);
  Result := FFrame[CI].PushToHardware(Err);
  FFrame[CI].SyncCtrlToUI;
end;

function TfrmMain.TunerBusy(CI: Integer): Boolean;
begin
  Result := FFrame[CI].SendBusy;
end;

// ── Auto-Tune UI-Steuerung ────────────────────────────────────────────────────

// Button in der Tab-Leiste: Silber, wenn bedienbar; ausgegraut (heller, graue Schrift), wenn nicht
procedure TfrmMain.StyleTabButton(APnl: TPanel; AEnabled: Boolean);
begin
  APnl.ParentBackground := False;
  APnl.BevelWidth := 1;
  if AEnabled then
  begin
    APnl.Color      := TColor($C0C0C0);   // Silber (wie der Balken in den Kanalkarten)
    APnl.Font.Color := clBlack;
    APnl.Cursor     := crHandPoint;
    if APnl.BevelOuter = bvNone then APnl.BevelOuter := bvRaised;
  end
  else
  begin
    APnl.Color      := TColor($D8D8D8);
    APnl.Font.Color := TColor($8C8C8C);
    APnl.Cursor     := crDefault;
    APnl.BevelOuter := bvNone;
  end;
  APnl.Enabled := AEnabled;
end;

// Gedrückt-Optik: Rahmen nach innen, solange die Maustaste unten ist
procedure TfrmMain.TabButtonDown(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  if (Sender as TPanel).Enabled then (Sender as TPanel).BevelOuter := bvLowered;
end;

procedure TfrmMain.TabButtonUp(Sender: TObject; Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  if (Sender as TPanel).Enabled then (Sender as TPanel).BevelOuter := bvRaised;
end;

function TfrmMain.TunerRunning: Boolean;
begin
  Result := not (FAutoTuner.Phase in [tpIdle, tpDone, tpFailed]);
end;

procedure TfrmMain.OnTuneStartClick(Sender: TObject);
begin
  if not FBtnTuneStart.Enabled then Exit;
  // Sicherheitsabfrage: Die Auto-Optimierung greift in die Anlage ein
  if Application.MessageBox(
       PChar('Die Auto-Optimierung stellt Kp und Tn der verbundenen Steuerung(en) im laufenden Betrieb um ' +
             'und sendet jede Änderung sofort an die Anlage (ohne Begrenzung gegenüber den Startwerten; ' +
             'Ausschläge sind möglich, nach jeder Änderung wird abgewartet, bis sich die Anlage beruhigt hat). ' +
             'Beim Abbrechen oder Fehlschlag werden die Ausgangswerte zurückgestellt und ebenfalls gesendet.' +
             LineEnding + LineEnding +
             'Tipp: Vorher die aktuellen Werte mit „Speichern“ sichern.' + LineEnding + LineEnding +
             'Auto-Optimierung jetzt starten?'),
       'Auto-Optimierung starten',
       MB_YESNO or MB_ICONQUESTION or MB_DEFBUTTON2) <> IDYES then
    Exit;
  FAutoTuner.Start;
  FTunerBar.Visible    := True;
  FBtnExcited.Visible  := False;
  FLblCoupling.Visible := FAutoTuner.CtrlCount = 2;
  UpdateTunerUI;
end;

procedure TfrmMain.OnTuneStopClick(Sender: TObject);
begin
  FAutoTuner.Stop;
  FTunerBar.Visible := False;
end;

procedure TfrmMain.OnExcitedClick(Sender: TObject);
begin
  FAutoTuner.UserExcited;
  FBtnExcited.Visible := False;
end;

procedure TfrmMain.UpdateTunerUI;
begin
  if FAutoTuner.Phase = tpIdle then
  begin
    FTunerBar.Visible := False;
    Exit;
  end;
  ShowTunerMsg;
  FBtnExcited.Visible  := (FAutoTuner.Phase = tpWaitExcitation);
  if FAutoTuner.CtrlCount = 2 then
    FLblCoupling.Caption := Format('Kopplung Stg. 1↔2: %d%%',
      [Round(FAutoTuner.CouplingIdx * 100)]);
end;

end.
