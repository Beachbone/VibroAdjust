unit uframe;
// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 JaKSo – siehe LICENSE

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Math, SyncObjs,
  LCLType, LCLIntf, Graphics, Controls, Forms, Dialogs,
  StdCtrls, ExtCtrls, ComCtrls, Spin, FlexiSwitch,
  TASeries, TAGraph,
  ucontroller, userial, uquality, ulegend;

type

  { TConnectJob }

  // Verbindungsaufbau in einem eigenen Thread: Port öffnen und zur Prüfung einmal die Parameter
  // lesen (antwortet dort eine Steuerung?). Blockiert die Oberfläche nicht – ein nicht belegter
  // oder hängender Port (z. B. Bluetooth) wartet nur im Thread – und lässt sich abbrechen.
  TConnectJob = class(TThread)
  private
    FLock:   SyncObjs.TCriticalSection;
    FPassed: Boolean;          // Thread hat sein Ergebnis festgelegt (kein Abbruch mehr möglich)
  public
    Port:      string;
    Serial:    TBilzSerial;    // bei Erfolg geöffnet; wird von der Oberfläche übernommen
    Tmp:       TControllerUnit;
    Ok:        Boolean;
    Cancelled: Boolean;
    Err:       string;
    constructor Create(const APort: string);
    destructor  Destroy; override;
    procedure Execute; override;
    // True = der Thread räumt selbst auf (Abbruch angenommen); False = war schon fertig
    function  RequestCancel: Boolean;
  end;

  { TframeSteuerung }

  TframeSteuerung = class(TFrame)
  private
    FCtrl:    TControllerUnit;
    FSerial:  TBilzSerial;
    FTmpCtrl:      TControllerUnit;   // Hilfsobjekt: Eingabefelder -> Werte, zum Vergleich mit dem Gerät
    FPnlSendHi:    TShape;            // orange Rahmen hinter "Senden" (ohne eigenes Fenster, damit er den Button nie überdeckt)
    FLblDirty:     TLabel;            // "Werte noch nicht übernommen"
    FPnlLegend:    TPanel;            // Legende der Statusfarben
    FConnectJob:   TConnectJob;   // läuft gerade ein Verbindungsaufbau?
    FConnectStart: TDateTime;
    FUnitIdx: Integer;
    FLoadedFile: string;               // Name der geladenen/gespeicherten Parameterdatei
    FOnLoadedFileChange: TNotifyEvent;

    // Container
    FScrollBox: TScrollBox;

    // A: Verbindungsleiste
    FCmbPort:    TComboBox;
    FBtnConnect: TButton;
    FShapeConn:  TShape;
    FLblConn:    TLabel;
    FChkSwMode:  TCheckBox;

    // B: Globale Parameter
    FGbGlobal:     TGroupBox;
    FCmbDitherFrq: TComboBox;   // Festwerte: 21|26|32|43|64|128 Hz
    FSeDitherStr:  TSpinEdit;   // 0..500 mA
    FSeRampVorab:  TSpinEdit;   // 0..255 Dig
    FSeRampSteig:  TSpinEdit;   // 4..300 Dig/s
    FTglRampFahrt: TFlexiSwitch;  // Ein/Aus
    FSeFenster:    TSpinEdit;   // 0..255 Dig

    // C: Live-Kopfzeile
    FPnlLive:   TPanel;
    FShapeLive: TShape;
    FLblLive:   TLabel;
    FLblQuality: TLabel;

    // D: Kanal-Karten (3x)
    FPnlCard:    array[0..2] of TPanel;
    FPnlBadge:   array[0..2] of TPanel;
    FLblBadge:   array[0..2] of TLabel;
    FLblIstwert: array[0..2] of TLabel;
    FLblDiff:    array[0..2] of TLabel;
    FSeSoll:     array[0..2] of TSpinEdit;
    FPbBar:      array[0..2] of TPaintBox;
    FSeKp:       array[0..2] of TFloatSpinEdit;
    FSeTn:       array[0..2] of TFloatSpinEdit;
    // Quelle je Parameter: EEPROM (per Software) oder POTI (Jumper/Poti auf der Platine)
    FCmbKpSrc, FCmbTnSrc, FCmbSollSrc: array[0..2] of TComboBox;
    FGCol:       array[0..2] of TPanel;   // Spalten der globalen Parameter (laufen mit den Karten)
    FLblActSep:  TLabel;
    FLayoutReady: Boolean;

    // E: Trend
    FChart:    TChart;
    FSeries:   array[0..2] of TLineSeries;
    FZeroLine: TLineSeries;
    FWinHi, FWinLo: TLineSeries;   // ±Fenster als gestrichelte Hilfslinien

    // F: Aktionsleiste
    FBtnSend, FBtnLoad, FBtnSave, FBtnDefaults: TButton;
    FRecoverDue: TDateTime;   // nächster stiller Versuch, eine behobene Störung zu erkennen
    FReReadDue:  TDateTime;   // 0 = nichts geplant; sonst: Parameter nach Reset neu einlesen
    FReReadTry:  Integer;
    FBtnStartStop, FBtnReset, FBtnOffset: TButton;
    FLblSendStatus: TLabel;
    FBtnCancelSend: TButton;

    // ── Hilfsroutinen ──────────────────────────────────────────────────────
    procedure BuildUI;
    procedure BuildConnBar   (AParent: TScrollBox; ATop, AW: Integer);
    procedure BuildGlobalGB  (AParent: TScrollBox; ATop, AW: Integer);
    procedure BuildLiveHeader(AParent: TScrollBox; ATop, AW: Integer);
    function  NewSrcCombo(AParent: TWinControl; X, Y, W: Integer;
                const AHwLabel: string): TComboBox;
    procedure BuildCards     (AParent: TScrollBox; ATop, AW: Integer);
    procedure BuildCard      (AKanal: Integer; AParent: TScrollBox;
                              ALeft, ATop, AW, AH: Integer);
    procedure BuildTrend     (AParent: TScrollBox; ATop, AW, AH: Integer);
    procedure BuildActionBar (AParent: TScrollBox; ATop, AW: Integer);

    function  Lbl(AParent: TWinControl; const AText: string;
                  X, Y, W, H: Integer; ABold: Boolean = False): TLabel;
    function  Btn(AParent: TWinControl; const AText: string;
                  X, Y, W, H: Integer): TButton;

    procedure UpdateSollFieldStates;

    // ── Events ────────────────────────────────────────────────────────────
    procedure EvtConnect   (Sender: TObject);
    procedure EvtPortDropDown(Sender: TObject);
    procedure StartConnect(const APort: string);
    procedure CancelConnect;
    procedure PollConnect;
    function  PortHistory: TStringList;
    procedure SelectDefaultPort;
    procedure RestoreSavedPort;
    procedure SaveUsedPort(const APort: string);
    procedure EvtStartStop (Sender: TObject);
    procedure EvtReset     (Sender: TObject);
    procedure EvtSend      (Sender: TObject);
    procedure EvtLoad      (Sender: TObject);
    procedure EvtSave      (Sender: TObject);
    procedure EvtDefaults  (Sender: TObject);
    procedure TryRecover;
    procedure EvtSwMode    (Sender: TObject);
    procedure EvtBarPaint  (Sender: TObject);
    // Leere Datei-Dialog-Ereignisse, siehe ExecuteFileDialog
    procedure SetLoadedFile(const AName: string);
    procedure EvtSrcChange (Sender: TObject);
    procedure EvtResize    (Sender: TObject);
    procedure ApplyLayout;
    procedure DlgCanClose  (Sender: TObject; var CanClose: Boolean);
    procedure DlgShow      (Sender: TObject);
    procedure DlgSelChange (Sender: TObject);
    procedure EvtOffset    (Sender: TObject);
    procedure EvtCancelSend(Sender: TObject);

    procedure PollSendTick;

  public
    constructor Create(AOwner: TComponent); override;
    destructor  Destroy; override;

    procedure SetController(AUnit: TControllerUnit; AIdx: Integer);
    procedure SyncParamsToCtrlOf(ATarget: TControllerUnit);
    procedure UpdateDirtyState;
    procedure ScheduleReRead;
    procedure DoReRead;
    procedure UpdateQualityLabel;
    procedure RefreshDisplay;
    procedure UpdateTrend;
    procedure SyncParamsToCtrl;
    procedure SyncCtrlToUI;
    procedure TimerTick;   // von umain.pas alle 500ms aufgerufen
    procedure PollLive;

    // Stößt eine nicht-blockierende Übertragung der aktuellen FCtrl-Werte an
    // die Hardware an (für den Ausrichten-Tab, der Sollwerte direkt ändert,
    // ohne den Umweg über die UI-Felder dieses Frames). Liefert True, wenn
    // die Übertragung erfolgreich VORGEMERKT wurde – der tatsächliche Sende-
    // /Retry-Vorgang läuft danach asynchron über TimerTick/PollSendTick,
    // Ergebnis wird in FLblSendStatus angezeigt.
    function PushToHardware(out AError: string): Boolean;
    function SendBusy: Boolean;   // True, solange eine Übertragung zur Steuerung läuft

    property Controller: TControllerUnit read FCtrl;
    property UnitIdx:    Integer         read FUnitIdx;
    // Dateiname (ohne Pfad) der zuletzt geladenen oder gespeicherten Parameter;
    // leer, sobald die Werte wieder aus der Steuerung gelesen wurden.
    property LoadedFile: string read FLoadedFile;

    // ── Fernsteuerung (uremote / MCP) ── ohne Dialoge, Rückgabe 'OK: …' bzw. 'FEHLER: …'
    // wie ein Klick auf "Verbinden" bzw. "Abbrechen" (Verbinden im Hintergrund-Thread)
    function  RemoteGuiConnect(const APort: string): string;
    function  RemoteGuiCancel: string;
    function RemoteConnect(const APort: string): string;
    function RemoteDisconnect: string;
    function RemoteRead: string;
    function RemoteSend: string;
    function RemoteReset: string;
    function RemoteLoad(const AFileName: string): string;
    function RemoteSave(const AFileName: string): string;
    function RemoteSetGlobal(const AName, AValue: string): string;
    function RemoteStatusLines: string;
    property OnLoadedFileChange: TNotifyEvent
      read FOnLoadedFileChange write FOnLoadedFileChange;
  end;

implementation

{$R *.lfm}

uses
  {$IFDEF WINDOWS}Win32Proc,{$ENDIF}
  IniFiles;

const
  CW = 960;

  KANAL_NAME:   array[0..2] of string = ('Kanal 1', 'Kanal 2', 'Kanal 3');
  TREND_COLORS: array[0..2] of TColor = (clTrendK1, clTrendK2, clTrendK3);

  CARD_W = 310;
  CARD_H = 216;

  // Kleinster Wertebereich des Diagramms (±Dig): die Istwerte sind ganze Zahlen, darunter
  // würde das Dither-Zittern von ±1 das Bild füllen
  TREND_MIN_RANGE = 5;

  // Senkrechte Aufteilung (Frame-Koordinaten); der Trend füllt den Rest
  GB_TOP     = 50;
  LIVE_TOP   = 165;
  CARDS_TOP  = 201;
  CHART_TOP  = CARDS_TOP + CARD_H + 8;   // 425
  ACTION_H   = 78;                       // Aktionsleiste inkl. Statuszeile und Legende
  CHART_MINH = 120;
  MIN_W      = CW;
  MIN_H      = CHART_TOP + CHART_MINH + 8 + ACTION_H + 8;
  CARD_G = 5;
  CARD_X: array[0..2] of Integer = (8, 8 + CARD_W + CARD_G, 8 + 2*(CARD_W + CARD_G));

// Datei, in der pro Steuerung der zuletzt benutzte COM-Port steht (neben der exe)
function PortIniFileName: string;
begin
  Result := ExtractFilePath(ParamStr(0)) + 'bilz_ports.ini';
end;

// Kurzer, lesbarer Adaptername für die Statuszeile
function ShortPortDesc(const ADesc: string): string;
begin
  Result := ADesc;
  Result := StringReplace(Result, 'Standardmäßige Seriell-über-Bluetooth-Verbindung', 'Bluetooth', [rfIgnoreCase]);
  Result := StringReplace(Result, 'USB Serial COM Port', 'USB-Seriell', [rfIgnoreCase]);
  Result := StringReplace(Result, 'USB Serial Port', 'USB-Seriell', [rfIgnoreCase]);
  // 'Prolific PL2303GT USB-Seriell' -> 'Prolific PL2303GT' (kürzer, Markenname genügt)
  if (Length(Result) > 14) and (Copy(Result, Length(Result) - 11, 12) = ' USB-Seriell') then
    Result := Copy(Result, 1, Length(Result) - 12);
  if Length(Result) > 24 then Result := Copy(Result, 1, 23) + '…';
end;

// 'COM3 (USB-Seriell)' bzw. nur 'COM3', wenn der Adapter nicht bekannt ist
function PortWithDesc(const APort: string): string;
var
  D: string;
begin
  D := ShortPortDesc(GetPortDescription(APort));
  if D = '' then Result := APort else Result := APort + ' (' + D + ')';
end;

// ── TConnectJob ───────────────────────────────────────────────────────────────

constructor TConnectJob.Create(const APort: string);
begin
  inherited Create(True);      // angehalten starten: erst Start nach dem Eintragen in die Oberfläche
  FreeOnTerminate := False;
  FLock := SyncObjs.TCriticalSection.Create;
  Port  := APort;
  Tmp   := TControllerUnit.Create;
end;

destructor TConnectJob.Destroy;
begin
  Serial.Free;
  Tmp.Free;
  FLock.Free;
  inherited Destroy;
end;

procedure TConnectJob.Execute;
var
  Try_: Integer;
  Canc: Boolean;
begin
  Serial := TBilzSerial.Create;
  try
    if Serial.Connect(Port) then
    begin
      // Die Steuerung braucht nach dem Öffnen manchmal einen Moment: bis zu 2 Versuche
      for Try_ := 1 to 2 do
      begin
        if Cancelled then Break;
        // Auch eine Störungsmeldung ist eine Antwort: die Steuerung ist da (z. B. kein Druck)
        if Serial.ReadParams(Tmp) or (Serial.LastFault <> 0) or Serial.DeviceBusy then
        begin
          Ok := True;
          Break;
        end;
        Err := 'Keine Antwort der Steuerung auf ' + Port + ' (' + Serial.LastError + ')';
        if Try_ < 2 then Sleep(300);
      end;
    end
    else
      Err := 'Port ' + Port + ' lässt sich nicht öffnen: ' + Serial.LastError;
  except
    on E: Exception do
    begin
      Ok := False;
      Err := E.Message;
    end;
  end;

  FLock.Enter;
  try
    FPassed := True;
    Canc := Cancelled;
    if Canc then FreeOnTerminate := True;   // Oberfläche hat sich schon abgewendet: selbst freigeben
  finally
    FLock.Leave;
  end;
  if Canc or (not Ok) then
  begin
    if Serial <> nil then Serial.Disconnect;   // Port wieder freigeben
    FreeAndNil(Serial);
    Ok := False;
  end;
end;

function TConnectJob.RequestCancel: Boolean;
begin
  FLock.Enter;
  try
    Result := not FPassed;
    if Result then Cancelled := True;
  finally
    FLock.Leave;
  end;
end;

// ── Konstruktor / Destruktor ──────────────────────────────────────────────────

constructor TframeSteuerung.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  FSerial  := TBilzSerial.Create;
  FTmpCtrl := TControllerUnit.Create;
  FUnitIdx := 0;
  BuildUI;
end;

destructor TframeSteuerung.Destroy;
begin
  if FConnectJob <> nil then
  begin
    if not FConnectJob.RequestCancel then FConnectJob.Free;   // sonst räumt der Thread selbst auf
    FConnectJob := nil;
  end;
  FSerial.Free;
  FTmpCtrl.Free;
  inherited Destroy;
end;

// ── Hilfsmethoden ────────────────────────────────────────────────────────────

function TframeSteuerung.Lbl(AParent: TWinControl; const AText: string;
  X, Y, W, H: Integer; ABold: Boolean): TLabel;
begin
  Result            := TLabel.Create(Self);
  Result.Parent     := AParent;
  Result.Caption    := AText;
  Result.SetBounds(X, Y, W, H);
  Result.AutoSize   := False;
  Result.Layout     := tlCenter;
  Result.ParentFont := False;
  if ABold then
    Result.Font.Style := [fsBold];
end;

function TframeSteuerung.Btn(AParent: TWinControl; const AText: string;
  X, Y, W, H: Integer): TButton;
begin
  Result         := TButton.Create(Self);
  Result.Parent  := AParent;
  Result.Caption := AText;
  Result.SetBounds(X, Y, W, H);
end;

// ── BuildUI ───────────────────────────────────────────────────────────────────

procedure TframeSteuerung.BuildUI;
begin
  FScrollBox             := TScrollBox.Create(Self);
  FScrollBox.Parent      := Self;
  FScrollBox.Align       := alClient;
  FScrollBox.BorderStyle := bsNone;
  FScrollBox.AutoScroll  := True;

  BuildConnBar   (FScrollBox,   8, CW);
  BuildGlobalGB  (FScrollBox,  GB_TOP, CW);
  BuildLiveHeader(FScrollBox, LIVE_TOP, CW);
  BuildCards     (FScrollBox, CARDS_TOP, CW);
  BuildTrend     (FScrollBox, CHART_TOP, CW, 194);
  BuildActionBar (FScrollBox, CHART_TOP + 194 + 8, CW);

  // Größenanpassung: alles läuft mit der Fenstergröße mit
  FScrollBox.OnResize := @EvtResize;
  FLayoutReady := True;
  ApplyLayout;
end;

// ── A: Verbindungsleiste ──────────────────────────────────────────────────────

procedure TframeSteuerung.BuildConnBar(AParent: TScrollBox; ATop, AW: Integer);
begin
  Lbl(AParent, 'COM-Port:', 8, ATop + 8, 62, 18, True);

  FCmbPort        := TComboBox.Create(Self);
  FCmbPort.Parent := AParent;
  FCmbPort.SetBounds(74, ATop + 4, 90, 26);
  FCmbPort.Style  := csDropDownList;
  GetAvailablePorts(FCmbPort.Items);
  if FCmbPort.Items.Count > 0 then FCmbPort.ItemIndex := 0;
  FCmbPort.OnDropDown := @EvtPortDropDown;

  FBtnConnect         := Btn(AParent, 'Verbinden', 170, ATop + 3, 86, 28);
  FBtnConnect.OnClick := @EvtConnect;

  FShapeConn             := TShape.Create(Self);
  FShapeConn.Parent      := AParent;
  FShapeConn.Shape       := stCircle;
  FShapeConn.SetBounds(264, ATop + 9, 16, 16);
  FShapeConn.Brush.Color := clStatusInaktiv;
  FShapeConn.Pen.Color   := clDkGray;

  FLblConn := Lbl(AParent, 'Nicht verbunden', 286, ATop + 8, 288, 18);

  FChkSwMode          := TCheckBox.Create(Self);
  FChkSwMode.Parent   := AParent;
  FChkSwMode.Caption  := 'Software-Modus (EEPROM)';
  FChkSwMode.SetBounds(580, ATop + 8, 192, 20);
  FChkSwMode.Checked  := True;
  FChkSwMode.OnChange := @EvtSwMode;
end;

// ── B: Globale Parameter ──────────────────────────────────────────────────────

procedure TframeSteuerung.BuildGlobalGB(AParent: TScrollBox; ATop, AW: Integer);
// Anordnung und Beschriftung wie in der alten Software (Screenshot-Vergleich):
//   Ditherfrequenz   | Rampenvorabschaltung | Rampenfahrt
//   Ditherstrom      | Rampen Steigung      | Fenstergröße
// Jede Spalte ist ein eigenes Panel, das ApplyLayout auf die Kanal-Karte darunter legt.
const
  LW = 150;           // Beschriftung
  EX = 158;           // Eingabefeld relativ zur Spalte
  EW = 70;  EH = 26;  // Eingabefeld
  UX = EX + EW + 6;   // Einheit relativ zur Spalte
  R1 = 8;   R2 = 44;  // Zeilen im Clientbereich der Gruppe
  GB_H = 108;         // Überschrift + zwei Zeilen + Rand
var
  GB: TGroupBox;
  I:  Integer;

  function Spin(AParentCtl: TWinControl; AX, AY, AMin, AMax, AVal: Integer): TSpinEdit;
  begin
    Result          := TSpinEdit.Create(Self);
    Result.Parent   := AParentCtl;
    Result.SetBounds(AX, AY, EW, EH);
    Result.MinValue := AMin;
    Result.MaxValue := AMax;
    Result.Value    := AVal;
  end;

begin
  GB         := TGroupBox.Create(Self);
  GB.Parent  := AParent;
  GB.Caption := 'Globale Parameter';
  GB.SetBounds(8, ATop, AW - 16, GB_H);
  FGbGlobal  := GB;

  for I := 0 to 2 do
  begin
    FGCol[I]            := TPanel.Create(Self);
    FGCol[I].Parent     := GB;
    FGCol[I].BevelOuter := bvNone;
    FGCol[I].ParentColor := True;
    FGCol[I].SetBounds(CARD_X[I] - 8, 0, CARD_W, GB_H - 24);
  end;

  // ─ Spalte 1 ─
  Lbl(FGCol[0], 'Ditherfrequenz:', 8, R1 + 4, LW, 18);
  FCmbDitherFrq        := TComboBox.Create(Self);
  FCmbDitherFrq.Parent := FGCol[0];
  FCmbDitherFrq.SetBounds(EX, R1, EW, EH);
  FCmbDitherFrq.Style  := csDropDownList;
  for I := 0 to High(DITHER_FREQS) do
    FCmbDitherFrq.Items.Add(IntToStr(DITHER_FREQS[I]));
  FCmbDitherFrq.ItemIndex := 2;  // 32 Hz
  Lbl(FGCol[0], 'Hz', UX, R1 + 4, 40, 18);

  Lbl(FGCol[0], 'Ditherstrom:', 8, R2 + 4, LW, 18);
  FSeDitherStr := Spin(FGCol[0], EX, R2, 0, 500, 100);
  Lbl(FGCol[0], 'mA', UX, R2 + 4, 40, 18);

  // ─ Spalte 2 ─
  Lbl(FGCol[1], 'Rampenvorabschaltung:', 8, R1 + 4, LW, 18);
  FSeRampVorab := Spin(FGCol[1], EX, R1, 0, 255, 10);
  Lbl(FGCol[1], 'Digits', UX, R1 + 4, 50, 18);

  // Rampen Steigung = Rampenzeit in Sekunden (Paketwert = 1024 / Sekunden)
  Lbl(FGCol[1], 'Rampen Steigung:', 8, R2 + 4, LW, 18);
  FSeRampSteig := Spin(FGCol[1], EX, R2, 4, 300, 64);
  Lbl(FGCol[1], 'sec', UX, R2 + 4, 40, 18);

  // ─ Spalte 3 ─
  Lbl(FGCol[2], 'Rampenfahrt:', 8, R1 + 4, LW, 18);
  FTglRampFahrt := TFlexiSwitch.Create(Self);
  FTglRampFahrt.Parent         := FGCol[2];
  FTglRampFahrt.SetBounds(EX, R1 + 3, 58, 20);
  FTglRampFahrt.LeftCaption    := 'AUS';
  FTglRampFahrt.RightCaption   := 'EIN';
  FTglRampFahrt.LeftBgrdColor  := TColor($00909090);   // AUS: grau
  FTglRampFahrt.RightBgrdColor := TColor($0000A000);   // EIN: grün
  FTglRampFahrt.Font.Color     := clWhite;
  FTglRampFahrt.Font.Size      := 7;
  FTglRampFahrt.Font.Style     := [fsBold];
  FTglRampFahrt.Checked        := False;

  Lbl(FGCol[2], 'Fenstergröße:', 8, R2 + 4, LW, 18);
  FSeFenster := Spin(FGCol[2], EX, R2, 0, 255, 10);
  Lbl(FGCol[2], 'Digits', UX, R2 + 4, 50, 18);
end;

// ── C: Live-Kopfzeile ─────────────────────────────────────────────────────────

procedure TframeSteuerung.BuildLiveHeader(AParent: TScrollBox; ATop, AW: Integer);
var
  L: TLabel;
begin
  FPnlLive            := TPanel.Create(Self);
  FPnlLive.Parent     := AParent;
  FPnlLive.SetBounds(8, ATop, AW - 16, 28);
  FPnlLive.BevelOuter := bvNone;
  FPnlLive.Color      := clBrandSilver;

  L            := Lbl(FPnlLive, 'LIVE-ANZEIGE', 0, 5, 100, 18, True);
  L.Font.Color := clBrandBlue;

  FShapeLive             := TShape.Create(Self);
  FShapeLive.Parent      := FPnlLive;
  FShapeLive.Shape       := stCircle;
  FShapeLive.SetBounds(108, 7, 14, 14);
  FShapeLive.Brush.Color := clStatusInaktiv;
  FShapeLive.Pen.Color   := clDkGray;

  FLblLive := Lbl(FPnlLive, 'Steuerung – nicht verbunden', 130, 5, 200, 18);

  // Gütekennzahlen aus dem laufenden Betrieb (Anteil im Fenster, Abweichung, Erholungszeit)
  FLblQuality := Lbl(FPnlLive, '', 330, 5, AW - 16 - 338, 18);
  FLblQuality.Font.Style := [fsBold];
  FLblQuality.ShowHint := True;
  FLblQuality.Hint := 'Gütekennzahlen der letzten 5 Minuten (nur im Auslesen-Betrieb):' + LineEnding +
    'Im Fenster = Anteil der Zeit, in der alle Kanäle innerhalb der Fenstergröße lagen.' + LineEnding +
    'Erholung = mittlere Zeit von einer Störung (> 3 x Fenster) bis alle Kanäle wieder' + LineEnding +
    'innerhalb von 2 x Fenster liegen. Kanäle mit Sollwert-Quelle POTI zählen nicht mit.';
end;

// ── D: Kanal-Karten ──────────────────────────────────────────────────────────

procedure TframeSteuerung.BuildCards(AParent: TScrollBox; ATop, AW: Integer);
var
  I: Integer;
begin
  for I := 0 to 2 do
    BuildCard(I, AParent, CARD_X[I], ATop, CARD_W, CARD_H);
end;

// AHwLabel: Beschriftung der Platinen-Quelle. Kp/Tn werden per Jumper eingestellt
// ('JUMPER'), der Sollwert per Poti ('POTI') – wie in der Originalsoftware.
function TframeSteuerung.NewSrcCombo(AParent: TWinControl; X, Y, W: Integer;
  const AHwLabel: string): TComboBox;
begin
  Result          := TComboBox.Create(Self);
  Result.Parent   := AParent;
  Result.SetBounds(X, Y, W, 24);
  Result.Style    := csDropDownList;
  Result.Items.Add('EEPROM');
  Result.Items.Add(AHwLabel);
  Result.ItemIndex := 0;
  Result.OnChange := @EvtSrcChange;
end;

procedure TframeSteuerung.BuildCard(AKanal: Integer; AParent: TScrollBox;
  ALeft, ATop, AW, AH: Integer);
// Aufbau: Kopf, Istwert/Differenz, Balken, darunter eine Tabelle
//   Sollwert | Wert | Einheit | Quelle (EEPROM/POTI)
//   Kp       | Wert |         | Quelle
//   Tn       | Wert | s       | Quelle
// Breite Elemente hängen mit Anchors an beiden Rändern und wachsen mit.
const
  GL = 8;     // Beschriftung
  GE = 70;    // Eingabefeld
  GU = 158;   // Einheit
  GS = 196;   // Quelle
  Y1 = 124;  Y2 = 154;  Y3 = 184;   // Zeilen der Tabelle
var
  Card, Hdr, Badge, Sep: TPanel;
  L: TLabel;

  procedure Row(const ACaption, AUnit: string; AY: Integer; ASpin: TWinControl;
    ACombo: TComboBox);
  var
    Cap: TLabel;
  begin
    Cap := Lbl(Card, ACaption, GL, AY + 3, 58, 18);
    // Sollwert in der Farbe der Trendlinie dieses Kanals: so ist erkennbar, welche Kurve zu welchem Kanal gehört
    if ASpin = FSeSoll[AKanal] then
    begin
      Cap.Font.Color   := TREND_COLORS[AKanal];
      Cap.Font.Style   := [fsBold];
      ASpin.Font.Color := TREND_COLORS[AKanal];
      ASpin.Font.Style := [fsBold];
    end;
    ASpin.Parent := Card;
    ASpin.SetBounds(GE, AY, 84, 24);
    if AUnit <> '' then Lbl(Card, AUnit, GU, AY + 3, 34, 18);
    ACombo.SetBounds(GS, AY, 100, 24);
  end;

begin
  Card             := TPanel.Create(Self);
  Card.Parent      := AParent;
  Card.SetBounds(ALeft, ATop, AW, AH);
  Card.BevelOuter  := bvNone;
  Card.BevelInner  := bvNone;
  Card.Color       := clWhite;
  FPnlCard[AKanal] := Card;

  Hdr            := TPanel.Create(Self);
  Hdr.Parent     := Card;
  Hdr.SetBounds(0, 0, AW, 30);
  Hdr.Anchors    := [akLeft, akTop, akRight];
  Hdr.BevelOuter := bvNone;
  Hdr.Color      := clBrandBlue;

  L            := Lbl(Hdr, KANAL_NAME[AKanal], 8, 6, 120, 18, True);
  L.Font.Color := clWhite;

  Badge              := TPanel.Create(Self);
  Badge.Parent       := Hdr;
  Badge.SetBounds(AW - 72, 5, 68, 20);
  Badge.Anchors      := [akTop, akRight];
  Badge.BevelOuter   := bvNone;
  Badge.Color        := clStatusInaktiv;
  FPnlBadge[AKanal] := Badge;

  FLblBadge[AKanal]            := Lbl(Badge, '', 0, 3, 68, 14, True);   // bewusst ohne Text (siehe Legende)
  Badge.ShowHint := True;
  FLblBadge[AKanal].Alignment  := taCenter;
  FLblBadge[AKanal].Font.Color := clWhite;
  FLblBadge[AKanal].Font.Size  := 7;

  // Istwert (groß) — Integer-Digits vom Hardware-Readback
  FLblIstwert[AKanal]           := Lbl(Card, '--- Dig', 8, 33, AW - 16, 38, True);
  FLblIstwert[AKanal].Font.Size := 15;
  FLblIstwert[AKanal].Font.Color := TREND_COLORS[AKanal];   // Live-Wert in der Farbe der Trendlinie des Kanals
  FLblIstwert[AKanal].Anchors   := [akLeft, akTop, akRight];

  FLblDiff[AKanal]            := Lbl(Card, '±0 Dig', 8, 73, AW - 16, 18);
  FLblDiff[AKanal].Font.Color := clStatusInaktiv;
  FLblDiff[AKanal].Anchors    := [akLeft, akTop, akRight];

  // Balken Ist gegen Soll
  FPbBar[AKanal]         := TPaintBox.Create(Self);
  FPbBar[AKanal].Parent  := Card;
  FPbBar[AKanal].SetBounds(8, 96, AW - 16, 16);
  FPbBar[AKanal].Anchors := [akLeft, akTop, akRight];
  FPbBar[AKanal].Tag     := AKanal;
  FPbBar[AKanal].OnPaint := @EvtBarPaint;

  Sep            := TPanel.Create(Self);
  Sep.Parent     := Card;
  Sep.SetBounds(4, 118, AW - 8, 1);
  Sep.Anchors    := [akLeft, akTop, akRight];
  Sep.BevelOuter := bvNone;
  Sep.Color      := clSilver;

  // Sollwert: 10..990 Dig
  FSeSoll[AKanal]          := TSpinEdit.Create(Self);
  FSeSoll[AKanal].MinValue := 10;   // Hardwarebereich 10..990 (Rohwert 0 würde die Steuerung auf POTI schalten)
  FSeSoll[AKanal].MaxValue := 990;
  FSeSoll[AKanal].Value    := 0;
  FSeSoll[AKanal].Tag      := AKanal;
  FCmbSollSrc[AKanal]      := NewSrcCombo(Card, 0, 0, 100, 'POTI');
  Row('Sollwert:', 'Dig', Y1, FSeSoll[AKanal], FCmbSollSrc[AKanal]);

  // Kp: 0.01..19.99
  FSeKp[AKanal]               := TFloatSpinEdit.Create(Self);
  FSeKp[AKanal].MinValue      := 0.01;
  FSeKp[AKanal].MaxValue      := 19.99;
  FSeKp[AKanal].Increment     := 0.01;
  FSeKp[AKanal].DecimalPlaces := 2;
  FSeKp[AKanal].Value         := 2.80;
  FSeKp[AKanal].Tag           := AKanal;
  FCmbKpSrc[AKanal]           := NewSrcCombo(Card, 0, 0, 100, 'JUMPER');
  Row('Kp:', '', Y2, FSeKp[AKanal], FCmbKpSrc[AKanal]);

  // Tn: 0.01..19.99 s
  FSeTn[AKanal]               := TFloatSpinEdit.Create(Self);
  FSeTn[AKanal].MinValue      := 0.01;
  FSeTn[AKanal].MaxValue      := 19.99;
  FSeTn[AKanal].Increment     := 0.01;
  FSeTn[AKanal].DecimalPlaces := 2;
  FSeTn[AKanal].Value         := 1.80;
  FSeTn[AKanal].Tag           := AKanal + 10;
  FCmbTnSrc[AKanal]           := NewSrcCombo(Card, 0, 0, 100, 'JUMPER');
  Row('Tn:', 's', Y3, FSeTn[AKanal], FCmbTnSrc[AKanal]);
end;

// ── E: Trend-Chart ────────────────────────────────────────────────────────────

procedure TframeSteuerung.BuildTrend(AParent: TScrollBox; ATop, AW, AH: Integer);
var
  I: Integer;
begin
  FChart                          := TChart.Create(Self);
  FChart.Parent                   := AParent;
  FChart.SetBounds(8, ATop, AW - 16, AH);
  FChart.Title.Visible            := False;
  FChart.Legend.Visible           := False;
  FChart.Color                    := clBrandSilver;
  FChart.BottomAxis.Title.Caption := 'Schritt';
  FChart.LeftAxis.Title.Caption   := 'Diff [Dig]';

  // Fenstergrenzen (±Fenster) gestrichelt grün hinter den Kurven
  FWinHi := TLineSeries.Create(FChart);
  FWinLo := TLineSeries.Create(FChart);
  FWinHi.SeriesColor     := clStatusOK;
  FWinHi.LinePen.Style   := psDash;
  FWinHi.Pointer.Visible := False;
  FWinLo.SeriesColor     := clStatusOK;
  FWinLo.LinePen.Style   := psDash;
  FWinLo.Pointer.Visible := False;
  FChart.AddSeries(FWinHi);
  FChart.AddSeries(FWinLo);

  // Nulllinie (Regeldifferenz 0): schwarz und dick, damit sie sich klar von den
  // Kanalkurven und dem Gitter abhebt
  FZeroLine                 := TLineSeries.Create(FChart);
  FZeroLine.SeriesColor     := clBlack;
  FZeroLine.LinePen.Width   := 3;
  FZeroLine.Pointer.Visible := False;
  FChart.AddSeries(FZeroLine);
  FZeroLine.AddXY(0, 0);
  FZeroLine.AddXY(TREND_SIZE - 1, 0);

  for I := 0 to 2 do
  begin
    FSeries[I]               := TLineSeries.Create(FChart);
    FSeries[I].Title         := KANAL_NAME[I];
    FSeries[I].SeriesColor   := TREND_COLORS[I];
    FSeries[I].LinePen.Width := 2;
    FSeries[I].Pointer.Visible := False;
    FChart.AddSeries(FSeries[I]);
  end;
end;

// ── F: Aktionsleiste ─────────────────────────────────────────────────────────

procedure TframeSteuerung.BuildActionBar(AParent: TScrollBox; ATop, AW: Integer);
begin
  // Kein "Lesen"-Button mehr: Die Parameter werden beim Verbinden gelesen, nach dem
  // Senden (mit Prüfung) und nach einem Reset automatisch neu eingelesen.
  // oranger Rahmen hinter dem Senden-Button: erscheint, wenn Eingaben noch nicht gesendet sind
  FPnlSendHi := TShape.Create(Self);
  FPnlSendHi.Parent     := AParent;
  FPnlSendHi.Shape      := stRoundRect;
  FPnlSendHi.SetBounds(5, ATop - 3, 84, 34);
  FPnlSendHi.Brush.Color := clStatusWarnung;
  FPnlSendHi.Pen.Style  := psClear;
  FPnlSendHi.Visible    := False;

  FBtnSend         := Btn(AParent, 'Senden',    8,        ATop, 78, 28);
  FBtnSend.OnClick := @EvtSend;
  FBtnSend.Enabled := False;

  FLblActSep := Lbl(AParent, '|', 92, ATop, 12, 28);
  FLblActSep.Font.Color := clSilver;

  FBtnLoad         := Btn(AParent, 'Laden',     110,      ATop, 78, 28);
  FBtnLoad.OnClick := @EvtLoad;

  FBtnSave         := Btn(AParent, 'Speichern', 194,      ATop, 78, 28);
  FBtnSave.OnClick := @EvtSave;

  FBtnDefaults         := Btn(AParent, 'Standardwerte', 278, ATop, 110, 28);
  FBtnDefaults.OnClick := @EvtDefaults;
  FBtnDefaults.ShowHint := True;
  FBtnDefaults.Hint    := 'Trägt die Standardwerte ein (kein Senden): Kp 2,0 · Tn 1,8 · 43 Hz · 133 mA · Vorab 50 · Rampe 60 s EIN · Fenster 1';

  FLblDirty := Lbl(AParent, '●  Werte noch nicht übernommen – bitte „Senden“', 398, ATop + 5, 420, 20);
  FLblDirty.Font.Style := [fsBold];
  FLblDirty.Font.Color := clStatusWarnung;
  FLblDirty.Visible    := False;

  FBtnOffset         := Btn(AParent, '+150 Dig', AW - 256, ATop, 78, 28);
  FBtnOffset.OnClick := @EvtOffset;
  FBtnOffset.Enabled := False;

  FBtnReset         := Btn(AParent, 'Reset',    AW - 170, ATop, 78, 28);
  FBtnReset.OnClick := @EvtReset;
  FBtnReset.Enabled := False;

  FBtnStartStop            := Btn(AParent, 'Auslesen', AW - 84, ATop, 76, 28);
  FBtnStartStop.Font.Style := [fsBold];
  FBtnStartStop.OnClick    := @EvtStartStop;
  FBtnStartStop.Enabled    := False;

  FLblSendStatus := Lbl(AParent, '', 8, ATop + 34, AW - 100, 18);
  FLblSendStatus.Font.Color := clNavy;

  FBtnCancelSend           := Btn(AParent, 'Abbrechen', AW - 84, ATop + 32, 76, 24);
  FBtnCancelSend.OnClick   := @EvtCancelSend;
  FBtnCancelSend.Visible   := False;

  // Legende der Statusfarben (die Kanal-Chips haben keinen Text mehr)
  FPnlLegend := TPanel.Create(Self);
  FPnlLegend.Parent     := AParent;
  FPnlLegend.SetBounds(8, ATop + 56, 700, 20);
  FPnlLegend.BevelOuter := bvNone;
  FPnlLegend.ParentColor := True;
  BuildStatusLegend(Self, FPnlLegend, 0, 0);
end;

// ── Layout: alles läuft mit der Fenstergröße mit ──────────────────────────────

procedure TframeSteuerung.EvtResize(Sender: TObject);
begin
  ApplyLayout;
end;

procedure TframeSteuerung.ApplyLayout;
var
  W, H, I, CWd, ChartH, ActTop, GbInset: Integer;
begin
  if not FLayoutReady then Exit;
  // Mindestgröße: darunter erscheinen Scrollbalken statt gequetschter Elemente
  W := Max(FScrollBox.ClientWidth,  MIN_W);
  H := Max(FScrollBox.ClientHeight, MIN_H);

  FGbGlobal.Width := W - 16;
  FPnlLive.Width  := W - 16;
  FLblQuality.Width := Max(100, FPnlLive.Width - FLblQuality.Left - 8);

  // drei gleich breite Karten
  CWd := (W - 16 - 2 * CARD_G) div 3;
  GbInset := FGbGlobal.Left + (FGbGlobal.Width - FGbGlobal.ClientWidth) div 2;
  for I := 0 to 2 do
  begin
    FPnlCard[I].SetBounds(8 + I * (CWd + CARD_G), CARDS_TOP, CWd, CARD_H);
    // Spalten der globalen Parameter genau über die Karte legen
    FGCol[I].SetBounds(FPnlCard[I].Left - GbInset, 0, CWd, FGCol[I].Height);
  end;

  // Trend füllt die restliche Höhe, die Aktionsleiste sitzt darunter
  ChartH := H - CHART_TOP - 8 - ACTION_H - 8;
  if ChartH < CHART_MINH then ChartH := CHART_MINH;
  FChart.SetBounds(8, CHART_TOP, W - 16, ChartH);

  ActTop := CHART_TOP + ChartH + 8;
  FBtnSend.Top := ActTop;  FLblActSep.Top := ActTop;
  FPnlSendHi.Top := ActTop - 3;
  FLblDirty.Top := ActTop + 5;
  FPnlLegend.Top := ActTop + 56;
  FBtnLoad.Top := ActTop;  FBtnSave.Top := ActTop;  FBtnDefaults.Top := ActTop;
  FBtnOffset.SetBounds(W - 256, ActTop, 78, 28);
  FBtnReset.SetBounds(W - 170, ActTop, 78, 28);
  FBtnStartStop.SetBounds(W - 84, ActTop, 76, 28);
  FLblSendStatus.SetBounds(8, ActTop + 34, W - 100, 18);
  FBtnCancelSend.SetBounds(W - 84, ActTop + 32, 76, 24);
end;

// ── SetController / Sync ──────────────────────────────────────────────────────

procedure TframeSteuerung.SetController(AUnit: TControllerUnit; AIdx: Integer);
begin
  FCtrl    := AUnit;
  FUnitIdx := AIdx;
  RestoreSavedPort;   // zuletzt benutzten COM-Port dieser Steuerung vorwählen
  if Assigned(FCtrl) then
    SyncCtrlToUI;
end;

procedure TframeSteuerung.SyncCtrlToUI;
var
  I, F: Integer;
begin
  if FCtrl = nil then Exit;

  FCmbDitherFrq.ItemIndex := 2;  // Fallback: 32 Hz
  for F := 0 to High(DITHER_FREQS) do
    if DITHER_FREQS[F] = FCtrl.Globals.DitherFreq then
    begin
      FCmbDitherFrq.ItemIndex := F;
      Break;
    end;

  FSeDitherStr.Value  := FCtrl.Globals.DitherStrom;
  FSeRampVorab.Value  := FCtrl.Globals.RampVorab;
  FSeRampSteig.Value  := FCtrl.Globals.RampSteig;
  FSeFenster.Value    := FCtrl.Globals.Fenster;

  FTglRampFahrt.Checked := FCtrl.Globals.RampFahrt;

  FChkSwMode.Checked := FCtrl.SwMode;

  for I := 0 to 2 do
  begin
    FSeSoll[I].Value := FCtrl.Channels[I].Soll;
    FSeKp[I].Value   := FCtrl.Channels[I].Kp;
    FSeTn[I].Value   := FCtrl.Channels[I].Tn;
    FCmbKpSrc[I].ItemIndex   := Ord(FCtrl.Channels[I].KpSrc);
    FCmbTnSrc[I].ItemIndex   := Ord(FCtrl.Channels[I].TnSrc);
    FCmbSollSrc[I].ItemIndex := Ord(FCtrl.Channels[I].SollSrc);
  end;
  UpdateSollFieldStates;
end;

procedure TframeSteuerung.SyncParamsToCtrl;
begin
  SyncParamsToCtrlOf(FCtrl);
end;

// Eingabefelder in die Werte von ATarget übernehmen (FCtrl zum Senden, FTmpCtrl zum Vergleichen)
procedure TframeSteuerung.SyncParamsToCtrlOf(ATarget: TControllerUnit);
var
  I: Integer;
begin
  if ATarget = nil then Exit;

  if FCmbDitherFrq.ItemIndex >= 0 then
    ATarget.Globals.DitherFreq := DITHER_FREQS[FCmbDitherFrq.ItemIndex]
  else
    ATarget.Globals.DitherFreq := 32;

  ATarget.Globals.DitherStrom := FSeDitherStr.Value;
  ATarget.Globals.RampVorab   := FSeRampVorab.Value;
  ATarget.Globals.RampSteig   := FSeRampSteig.Value;
  ATarget.Globals.RampFahrt   := FTglRampFahrt.Checked;
  ATarget.Globals.Fenster     := FSeFenster.Value;
  ATarget.SwMode              := FChkSwMode.Checked;

  for I := 0 to 2 do
  begin
    ATarget.Channels[I].Soll := FSeSoll[I].Value;
    ATarget.Channels[I].Kp   := FSeKp[I].Value;
    ATarget.Channels[I].Tn   := FSeTn[I].Value;
    ATarget.Channels[I].KpSrc   := TParamSource(Max(0, FCmbKpSrc[I].ItemIndex));
    ATarget.Channels[I].TnSrc   := TParamSource(Max(0, FCmbTnSrc[I].ItemIndex));
    ATarget.Channels[I].SollSrc := TParamSource(Max(0, FCmbSollSrc[I].ItemIndex));
  end;
end;

// Sind Werte in den Eingabefeldern geändert, aber noch nicht an die Steuerung gesendet?
// Dann den Button "Senden" hervorheben (orange Rahmen) und einen Hinweistext zeigen.
procedure TframeSteuerung.UpdateDirtyState;
var
  Dirty: Boolean;
begin
  Dirty := False;
  if (FCtrl <> nil) and FCtrl.Connected and FCtrl.RealHardware and FCtrl.CommOk
     and (not FSerial.SendPending) and (FConnectJob = nil) then
  begin
    SyncParamsToCtrlOf(FTmpCtrl);
    Dirty := FSerial.DiffersFromDevice(FTmpCtrl);
  end;
  FPnlSendHi.Visible := Dirty;
  FLblDirty.Visible  := Dirty;
end;

procedure TframeSteuerung.UpdateSollFieldStates;
var
  I: Integer;
begin
  for I := 0 to 2 do
  begin
    // Wert nur änderbar im Software-Modus UND wenn die Quelle EEPROM ist
    // (bei POTI kommt der Wert von der Platine, gesendet wird 0).
    FSeSoll[I].Enabled := FChkSwMode.Checked and (FCmbSollSrc[I].ItemIndex <= 0);
    FSeKp[I].Enabled   := FChkSwMode.Checked and (FCmbKpSrc[I].ItemIndex <= 0);
    FSeTn[I].Enabled   := FChkSwMode.Checked and (FCmbTnSrc[I].ItemIndex <= 0);
    FCmbSollSrc[I].Enabled := FChkSwMode.Checked;
    FCmbKpSrc[I].Enabled   := FChkSwMode.Checked;
    FCmbTnSrc[I].Enabled   := FChkSwMode.Checked;
  end;
end;

procedure TframeSteuerung.EvtSrcChange(Sender: TObject);
begin
  UpdateSollFieldStates;
end;

// ── RefreshDisplay ────────────────────────────────────────────────────────────

// Gütekennzahlen in der Live-Zeile: Farbe nach Anteil der Zeit im Fenster
procedure TframeSteuerung.UpdateQualityLabel;
var
  Pct: Double;
begin
  if (FCtrl = nil) or (not FCtrl.Connected) then Exit;
  if FCtrl.Quality.SampleCount < Q_MIN_SAMPLES then
  begin
    FLblQuality.Font.Color := clGray;
    if FCtrl.Running then
      FLblQuality.Caption := 'Güte: sammle Daten …'
    else
      FLblQuality.Caption := 'Güte: mit „Auslesen“ starten';
    Exit;
  end;
  Pct := FCtrl.Quality.InWindowPct;
  if Pct >= 90 then
    FLblQuality.Font.Color := clStatusOK
  else if Pct >= 70 then
    FLblQuality.Font.Color := clStatusWarnung
  else
    FLblQuality.Font.Color := clStatusFehler;
  FLblQuality.Caption := FCtrl.Quality.Summary;
  if not FCtrl.Running then
    FLblQuality.Caption := FLblQuality.Caption + '  (pausiert)';
end;

procedure TframeSteuerung.RefreshDisplay;
var
  I: Integer;
  S: TChStatus;
  D: Double;
begin
  if FCtrl = nil then Exit;

  if FCtrl.Connected then
  begin
    // Grün nur, wenn die Hardware wirklich geantwortet hat (Port offen reicht nicht)
    if FCtrl.RealHardware and not FCtrl.CommOk then
    begin
      FShapeConn.Brush.Color := clStatusFehler;
      FLblConn.Caption       := PortWithDesc(FCtrl.ComPort) + '  –  Port offen, keine Antwort';
      FShapeLive.Brush.Color := clStatusFehler;
    end
    else
    begin
      FShapeConn.Brush.Color := clStatusOK;
      FLblConn.Caption       := PortWithDesc(FCtrl.ComPort) + '  –  Verbunden';
      if FCtrl.Running then
        FShapeLive.Brush.Color := clStatusRegelt
      else
        FShapeLive.Brush.Color := clStatusOK;
    end;
    FLblLive.Caption := Format('Steuerung %d  ·  %s', [FUnitIdx + 1, FCtrl.ComPort]);
    UpdateQualityLabel;
  end
  else
  begin
    FShapeConn.Brush.Color := clStatusInaktiv;
    if FConnectJob <> nil then
    begin
      FShapeConn.Brush.Color := clStatusWarnung;
      FLblConn.Caption := 'Verbinde mit ' + PortWithDesc(FConnectJob.Port) + ' …';
    end
    else if (FCmbPort.Text <> '') and (GetPortDescription(FCmbPort.Text) <> '') then
      FLblConn.Caption := 'Nicht verbunden  ·  ' + PortWithDesc(FCmbPort.Text)
    else
      FLblConn.Caption := 'Nicht verbunden';
    FShapeLive.Brush.Color := clStatusInaktiv;
    FLblLive.Caption := Format('Steuerung %d  –  nicht verbunden', [FUnitIdx + 1]);
    FLblQuality.Caption := '';
  end;

  if FConnectJob <> nil then
    FBtnConnect.Caption := 'Abbrechen'
  else if FCtrl.Connected then
    FBtnConnect.Caption := 'Trennen'
  else
    FBtnConnect.Caption := 'Verbinden';

  // Während der Verbindung ist die Portauswahl gesperrt und zeigt den tatsächlich benutzten
  // Port – sonst würde "Trennen, Verbinden" einen anderen als den angezeigten Port öffnen.
  FCmbPort.Enabled := (not FCtrl.Connected) and (FConnectJob = nil);
  if FCtrl.Connected and (FCmbPort.Text <> FCtrl.ComPort) and (FCtrl.ComPort <> '') then
    FCmbPort.ItemIndex := FCmbPort.Items.IndexOf(FCtrl.ComPort);

  if FCtrl.Running then
    FBtnStartStop.Caption := 'Pause'
  else
    FBtnStartStop.Caption := 'Auslesen';

  FBtnStartStop.Enabled := FCtrl.Connected;
  FBtnReset.Enabled     := FCtrl.Connected;
  FBtnOffset.Enabled    := FCtrl.Connected;
  FBtnSend.Enabled      := FCtrl.Connected;

  for I := 0 to 2 do
  begin
    S := FCtrl.Channels[I].Status;
    D := FCtrl.Channels[I].Ist - FCtrl.Channels[I].Soll;

    FLblIstwert[I].Caption := Format('%d Dig', [Round(FCtrl.Channels[I].Ist)]);
    if Round(D) >= 0 then
      FLblDiff[I].Caption := Format('+%d Dig', [Round(D)])
    else
      FLblDiff[I].Caption := Format('%d Dig', [Round(D)]);
    FLblDiff[I].Font.Color := ChStatusColor(S);
    FPnlBadge[I].Color     := ChStatusColor(S);
    FLblBadge[I].Caption   := '';              // Chip ohne Beschriftung, Farbe + Legende genügen
    FPnlBadge[I].Hint      := ChStatusText(S);

    FPbBar[I].Invalidate;
  end;
  UpdateDirtyState;
end;

// ── UpdateTrend ───────────────────────────────────────────────────────────────

procedure TframeSteuerung.UpdateTrend;
var
  I, J: Integer;
  M: Double;
begin
  if FCtrl = nil then Exit;
  M := TREND_MIN_RANGE;   // Mindestauflösung: die Werte sind ganze Digits, nie kleiner als ±5 skalieren
  for I := 0 to 2 do
  begin
    FSeries[I].Clear;
    for J := 0 to FCtrl.Trend[I].Count - 1 do
    begin
      FSeries[I].AddXY(J, FCtrl.Trend[I].Item(J));
      if Abs(FCtrl.Trend[I].Item(J)) > M then M := Abs(FCtrl.Trend[I].Item(J));
    end;
  end;
  if FCtrl.Globals.Fenster > M then M := FCtrl.Globals.Fenster;
  // symmetrisch um die Nulllinie, 10 % Luft; wächst bei größeren Abweichungen mit
  M := Ceil(M * 1.1);
  FChart.Extent.UseYMin := True;
  FChart.Extent.UseYMax := True;
  FChart.Extent.YMin    := -M;
  FChart.Extent.YMax    := M;
  // Fenstergrenzen nachführen, wenn die Fenstergröße geändert wurde
  FWinHi.Clear;
  FWinLo.Clear;
  if FCtrl.Globals.Fenster > 0 then
  begin
    FWinHi.AddXY(0, FCtrl.Globals.Fenster);
    FWinHi.AddXY(TREND_SIZE - 1, FCtrl.Globals.Fenster);
    FWinLo.AddXY(0, -FCtrl.Globals.Fenster);
    FWinLo.AddXY(TREND_SIZE - 1, -FCtrl.Globals.Fenster);
  end;
end;

// ── Bargraph-Zeichnung ────────────────────────────────────────────────────────

procedure TframeSteuerung.EvtBarPaint(Sender: TObject);
var
  PB:   TPaintBox;
  C:    TCanvas;
  W, H, K, MrkX: Integer;
  Diff, Fen, Pos: Double;
begin
  PB := Sender as TPaintBox;
  C  := PB.Canvas;
  W  := PB.Width;
  H  := PB.Height;
  K  := PB.Tag;

  C.Brush.Color := $C0C0C0;
  C.Pen.Style   := psClear;
  C.FillRect(0, 0, W, H);

  if (FCtrl = nil) or not FCtrl.Connected then Exit;

  Fen := FCtrl.Globals.Fenster;
  if Fen < 1 then Fen := 1;
  Diff := FCtrl.Channels[K].Ist - FCtrl.Channels[K].Soll;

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

  C.Brush.Color := ChStatusColor(FCtrl.Channels[K].Status);
  C.Pen.Color   := clBlack;
  C.Rectangle(MrkX - 4, 1, MrkX + 5, H - 1);
end;

// ── Event-Handler ─────────────────────────────────────────────────────────────

// ── COM-Port merken und vorbelegen ────────────────────────────────────────────

// Letzte benutzte Ports dieser Steuerung (zuletzt benutzter zuerst), aus bilz_ports.ini
function TframeSteuerung.PortHistory: TStringList;
var
  Ini: TIniFile;
  Sec, S: string;
begin
  Result := TStringList.Create;
  Result.Delimiter := ',';
  Result.StrictDelimiter := True;
  Sec := Format('Steuerung%d', [FUnitIdx + 1]);
  try
    Ini := TIniFile.Create(PortIniFileName);
    try
      Result.DelimitedText := Ini.ReadString(Sec, 'History', '');
      S := Ini.ReadString(Sec, 'Port', '');
      if (S <> '') and (Result.IndexOf(S) < 0) then Result.Add(S);   // alte Dateien ohne History
    finally
      Ini.Free;
    end;
  except
    // keine/defekte Datei: leere Liste
  end;
end;

// Port vorwählen: zuletzt benutzter, der gerade vorhanden ist; sonst der erste Nicht-Bluetooth-Port
// (Bluetooth-Ports stehen oft vorn, sind für die Steuerungen aber nie richtig)
procedure TframeSteuerung.SelectDefaultPort;
var
  H: TStringList;
  I, Idx: Integer;
begin
  if FCmbPort.Items.Count = 0 then Exit;
  H := PortHistory;
  try
    for I := 0 to H.Count - 1 do
    begin
      Idx := FCmbPort.Items.IndexOf(H[I]);
      if Idx >= 0 then
      begin
        FCmbPort.ItemIndex := Idx;
        Exit;
      end;
    end;
  finally
    H.Free;
  end;
  for I := 0 to FCmbPort.Items.Count - 1 do
    if Pos('bluetooth', LowerCase(GetPortDescription(FCmbPort.Items[I]))) = 0 then
    begin
      FCmbPort.ItemIndex := I;
      Exit;
    end;
  FCmbPort.ItemIndex := 0;
end;

procedure TframeSteuerung.RestoreSavedPort;
begin
  SelectDefaultPort;
end;

procedure TframeSteuerung.SaveUsedPort(const APort: string);
var
  Ini: TIniFile;
  H: TStringList;
  Sec: string;
begin
  if APort = '' then Exit;
  Sec := Format('Steuerung%d', [FUnitIdx + 1]);
  H := PortHistory;
  try
    if H.IndexOf(APort) >= 0 then H.Delete(H.IndexOf(APort));
    H.Insert(0, APort);
    while H.Count > 6 do H.Delete(H.Count - 1);
    try
      Ini := TIniFile.Create(PortIniFileName);
      try
        Ini.WriteString(Sec, 'Port', APort);
        Ini.WriteString(Sec, 'History', H.DelimitedText);
      finally
        Ini.Free;
      end;
    except
      // Merken ist nur Komfort
    end;
  finally
    H.Free;
  end;
end;

// Beim Aufklappen: Portliste neu einlesen (USB-Adapter wurden evtl. später eingesteckt)
procedure TframeSteuerung.EvtPortDropDown(Sender: TObject);
var
  Cur: string;
  Idx: Integer;
begin
  Cur := FCmbPort.Text;
  GetAvailablePorts(FCmbPort.Items);
  RefreshPortDescriptions;
  Idx := FCmbPort.Items.IndexOf(Cur);
  if Idx >= 0 then FCmbPort.ItemIndex := Idx
  else SelectDefaultPort;
end;

procedure TframeSteuerung.EvtConnect(Sender: TObject);
begin
  if FCtrl = nil then Exit;
  if FConnectJob <> nil then
  begin
    CancelConnect;               // der Button heißt während des Verbindens "Abbrechen"
    RefreshDisplay;
    Exit;
  end;
  if FCtrl.Connected then
  begin
    FSerial.Disconnect;
    FCtrl.Disconnect;
  end
  else
  begin
    if FCmbPort.Text = '' then
    begin
      ShowMessage('Bitte einen COM-Port auswählen.');
      Exit;
    end;
    StartConnect(FCmbPort.Text);
  end;
  RefreshDisplay;
end;

// Verbindungsaufbau im Hintergrund starten (blockiert die Oberfläche nicht)
procedure TframeSteuerung.StartConnect(const APort: string);
begin
  FConnectStart := Now;
  FLblSendStatus.Font.Color := clNavy;
  FLblSendStatus.Caption := 'Verbinde mit ' + APort + ' … (Abbrechen möglich)';
  FConnectJob := TConnectJob.Create(APort);
  FConnectJob.Start;
end;

procedure TframeSteuerung.CancelConnect;
begin
  if FConnectJob = nil then Exit;
  if not FConnectJob.RequestCancel then
    FConnectJob.Free        // war gerade fertig geworden: Ergebnis verwerfen (Destruktor gibt den Port frei)
  ;
  FConnectJob := nil;
  FLblSendStatus.Font.Color := clNavy;
  FLblSendStatus.Caption := 'Verbindungsaufbau abgebrochen.';
end;

// Ergebnis des Hintergrund-Verbindens übernehmen (aus dem Timer, 2x pro Sekunde)
procedure TframeSteuerung.PollConnect;
var
  Job: TConnectJob;
begin
  if FConnectJob = nil then Exit;
  if not FConnectJob.Finished then
  begin
    FLblSendStatus.Caption := Format('Verbinde mit %s … %d s (Abbrechen möglich)',
      [FConnectJob.Port, Round((Now - FConnectStart) * 86400)]);
    Exit;
  end;
  Job := FConnectJob;
  FConnectJob := nil;
  try
    if Job.Ok then
    begin
      FSerial.Free;                       // bisherigen (getrennten) Treiber ersetzen
      FSerial := Job.Serial;              // geöffneten Port aus dem Thread übernehmen
      Job.Serial := nil;
      FCtrl.Connect(Job.Port);
      FCtrl.RealHardware := True;
      // Parameter in die Steuerung übernehmen (kurzer, jetzt schneller Lesevorgang)
      if FSerial.ReadParams(FCtrl) then
      begin
        SyncCtrlToUI;
        SetLoadedFile('');
        SaveUsedPort(Job.Port);           // nur merken, wenn die Steuerung geantwortet hat
        FLblSendStatus.Caption := '';
      end
      else if FSerial.LastFault <> 0 then
      begin
        SaveUsedPort(Job.Port);           // die Steuerung hat geantwortet (mit einer Störung)
        FLblSendStatus.Font.Color := clStatusFehler;
        FLblSendStatus.Caption := 'Verbunden – ' + FSerial.LastError +
          '. Nach Beheben der Ursache „Reset“, dann „Auslesen“.';
      end
      else
      begin
        FLblSendStatus.Font.Color := clStatusFehler;
        FLblSendStatus.Caption := 'Verbunden, aber Lesen fehlgeschlagen: ' + FSerial.LastError;
      end;
    end
    else
    begin
      FLblSendStatus.Font.Color := clStatusFehler;
      // bewusst kein modaler Dialog: die Oberfläche soll auch bei Fehlschlägen bedienbar bleiben
      FLblSendStatus.Caption := 'Verbindung fehlgeschlagen: ' + Job.Err;
    end;
  finally
    Job.Free;
  end;
  RefreshDisplay;
end;

procedure TframeSteuerung.EvtStartStop(Sender: TObject);
begin
  if FCtrl = nil then Exit;
  FSerial.LogNote(Format('Auslesen-Klick: Running=%s Connected=%s Failure=%s',
    [BoolToStr(FCtrl.Running, True), BoolToStr(FCtrl.Connected, True),
     BoolToStr(FCtrl.Failure, True)]));
  if FCtrl.Running then
    FCtrl.StopRun
  else
  begin
    FCtrl.StartRun;
    FChart.ZoomFull;
  end;
  RefreshDisplay;
end;

procedure TframeSteuerung.EvtReset(Sender: TObject);
begin
  if FCtrl = nil then Exit;
  if FCtrl.RealHardware and not FSerial.SendReset then
  begin
    ShowMessage('Reset fehlgeschlagen: ' + FSerial.LastError);
    Exit;
  end;
  FCtrl.Reset;
  if FCtrl.RealHardware then ScheduleReRead;
  RefreshDisplay;
end;

procedure TframeSteuerung.EvtSend(Sender: TObject);
begin
  if FCtrl = nil then Exit;
  SyncParamsToCtrl;
  if not FCtrl.RealHardware then
  begin
    ShowMessage('Senden erfordert eine echte Hardware-Verbindung.');
    Exit;
  end;
  if FSerial.PrepareSend(FCtrl) then
  begin
    FLblSendStatus.Caption := 'Sende...';
    FBtnCancelSend.Visible := True;
  end
  else
    ShowMessage('Senden konnte nicht vorbereitet werden: ' + FSerial.LastError);
end;

procedure TframeSteuerung.EvtCancelSend(Sender: TObject);
begin
  FSerial.CancelSend;
  FLblSendStatus.Caption := 'Senden abgebrochen.';
  FBtnCancelSend.Visible := False;
end;

// Der Vista-Dialog (IFileDialog) brauchte hier nach dem Bestätigen mehrere
// Sekunden (Programmcode 0-16 ms, Rest im Dialog). LCL wählt
// ihn über WindowsVersion >= wvVista; für den Aufruf wird der Explorer-Stil
// (GetOpenFileName mit OFN_EXPLORER) erzwungen und die Version danach
// zurückgesetzt. Nicht ofOldStyleDialog (Win3.1-Optik). Die Aufrufer setzen
// zusätzlich leere OnShow/OnSelectionChange/OnCanClose-Ereignisse (siehe DlgShow).
function ExecuteFileDialog(ADlg: TOpenDialog): Boolean;
{$IFDEF WINDOWS}
var
  Saved: TWindowsVersion;
begin
  Saved := WindowsVersion;
  WindowsVersion := wvXP;
  try
    Result := ADlg.Execute;
  finally
    WindowsVersion := Saved;
  end;
end;
{$ELSE}
begin
  Result := ADlg.Execute;
end;
{$ENDIF}

const
  PARAM_FILE_FILTER =
    'Parameterdateien (*.blz;*.dat)|*.blz;*.dat|INI-Datei (*.ini)|*.ini|Alle Dateien (*.*)|*.*';

procedure TframeSteuerung.SetLoadedFile(const AName: string);
begin
  if AName = FLoadedFile then Exit;
  FLoadedFile := AName;
  if Assigned(FOnLoadedFileChange) then FOnLoadedFileChange(Self);
end;

// ── Fernsteuerung ────────────────────────────────────────────────────────────

function TframeSteuerung.RemoteConnect(const APort: string): string;
begin
  if FCtrl = nil then Exit('FEHLER: keine Steuerung');
  if FConnectJob <> nil then Exit('FEHLER: Verbindungsaufbau läuft bereits');
  if FCtrl.Connected then Exit('FEHLER: bereits verbunden (' + FCtrl.ComPort + ')');
  if not FSerial.Connect(APort) then
    Exit('FEHLER: Verbindung fehlgeschlagen: ' + FSerial.LastError);
  FCtrl.Connect(APort);
  FCtrl.RealHardware := True;
  FCmbPort.Text := APort;
  if FSerial.ReadParams(FCtrl) then
  begin
    SyncCtrlToUI;
    SetLoadedFile('');
    SaveUsedPort(APort);
    Result := 'OK: verbunden mit ' + APort + ', Parameter gelesen';
  end
  else
    Result := 'FEHLER: verbunden, aber Lesen fehlgeschlagen: ' + FSerial.LastError;
  RefreshDisplay;
end;

function TframeSteuerung.RemoteGuiConnect(const APort: string): string;
begin
  if FCtrl = nil then Exit('FEHLER: keine Steuerung');
  if FConnectJob <> nil then Exit('FEHLER: Verbindungsaufbau läuft bereits');
  if FCtrl.Connected then Exit('FEHLER: bereits verbunden (' + FCtrl.ComPort + ')');
  FCmbPort.ItemIndex := FCmbPort.Items.IndexOf(APort);
  if FCmbPort.ItemIndex < 0 then Exit('FEHLER: Port ' + APort + ' nicht in der Liste');
  StartConnect(APort);
  RefreshDisplay;
  Result := 'OK: Verbindungsaufbau gestartet (Hintergrund)';
end;

function TframeSteuerung.RemoteGuiCancel: string;
begin
  if FConnectJob = nil then Exit('FEHLER: kein Verbindungsaufbau aktiv');
  CancelConnect;
  RefreshDisplay;
  Result := 'OK: Verbindungsaufbau abgebrochen';
end;

function TframeSteuerung.RemoteDisconnect: string;
begin
  if FCtrl = nil then Exit('FEHLER: keine Steuerung');
  if not FCtrl.Connected then Exit('FEHLER: nicht verbunden');
  FSerial.Disconnect;
  FCtrl.Disconnect;
  RefreshDisplay;
  Result := 'OK: getrennt';
end;

function TframeSteuerung.RemoteRead: string;
begin
  if FCtrl = nil then Exit('FEHLER: keine Steuerung');
  if not FCtrl.RealHardware then Exit('FEHLER: keine echte Hardware-Verbindung');
  if not FSerial.ReadParams(FCtrl) then
    Exit('FEHLER: Lesen fehlgeschlagen: ' + FSerial.LastError);
  SyncCtrlToUI;
  SetLoadedFile('');
  Result := 'OK: Parameter aus der Steuerung gelesen';
end;

function TframeSteuerung.RemoteSend: string;
begin
  if FCtrl = nil then Exit('FEHLER: keine Steuerung');
  if not FCtrl.RealHardware then Exit('FEHLER: keine echte Hardware-Verbindung');
  SyncParamsToCtrl;  // Stand der Oberfläche übernehmen, wie beim Klick auf "Senden"
  if not FSerial.PrepareSend(FCtrl) then
    Exit('FEHLER: Senden nicht vorbereitet: ' + FSerial.LastError);
  FLblSendStatus.Caption := 'Sende...';
  FBtnCancelSend.Visible := True;
  Result := 'OK: Senden gestartet (läuft asynchron, Ergebnis im Status unter "Senden")';
end;

function TframeSteuerung.RemoteReset: string;
begin
  if FCtrl = nil then Exit('FEHLER: keine Steuerung');
  if FCtrl.RealHardware and not FSerial.SendReset then
    Exit('FEHLER: Reset fehlgeschlagen: ' + FSerial.LastError);
  FCtrl.Reset;
  if FCtrl.RealHardware then ScheduleReRead;
  RefreshDisplay;
  Result := 'OK: Reset ausgeführt';
end;

function TframeSteuerung.RemoteLoad(const AFileName: string): string;
var
  Err: string;
begin
  if FCtrl = nil then Exit('FEHLER: keine Steuerung');
  if not FileExists(AFileName) then Exit('FEHLER: Datei nicht gefunden: ' + AFileName);
  if SameText(ExtractFileExt(AFileName), '.ini') then
    FCtrl.LoadFromIni(AFileName, Format('Controller%d', [FUnitIdx + 1]))
  else
  begin
    Err := LoadBlzFile(AFileName, FCtrl);
    if Err <> '' then Exit('FEHLER: ' + Err);
  end;
  SyncCtrlToUI;
  SetLoadedFile(ExtractFileName(AFileName));
  Result := 'OK: geladen ' + ExtractFileName(AFileName);
end;

function TframeSteuerung.RemoteSave(const AFileName: string): string;
var
  Err: string;
begin
  if FCtrl = nil then Exit('FEHLER: keine Steuerung');
  SyncParamsToCtrl;
  if SameText(ExtractFileExt(AFileName), '.ini') then
    FCtrl.SaveToIni(AFileName, Format('Controller%d', [FUnitIdx + 1]))
  else
  begin
    Err := SaveBlzFile(AFileName, FCtrl, FSerial.Trailer1, FSerial.Trailer2);
    if Err <> '' then Exit('FEHLER: ' + Err);
  end;
  SetLoadedFile(ExtractFileName(AFileName));
  Result := 'OK: gespeichert ' + AFileName;
end;

function TframeSteuerung.RemoteSetGlobal(const AName, AValue: string): string;
var
  N, F: Integer;
  Ok: Boolean;
begin
  if FCtrl = nil then Exit('FEHLER: keine Steuerung');
  if AName = 'rampfahrt' then
  begin
    if (AValue = 'ein') or (AValue = '1') then FCtrl.Globals.RampFahrt := True
    else if (AValue = 'aus') or (AValue = '0') then FCtrl.Globals.RampFahrt := False
    else Exit('FEHLER: rampfahrt erwartet ein|aus');
    SyncCtrlToUI;
    Exit('OK: Rampenfahrt ' + AValue);
  end;
  if not TryStrToInt(AValue, N) then Exit('FEHLER: Zahl erwartet: ' + AValue);
  if AName = 'dither_freq' then
  begin
    Ok := False;
    for F := 0 to High(DITHER_FREQS) do
      if DITHER_FREQS[F] = N then Ok := True;
    if not Ok then Exit('FEHLER: dither_freq muss 21, 26, 32, 43, 64 oder 128 sein');
    FCtrl.Globals.DitherFreq := N;
  end
  else if AName = 'dither_strom' then
  begin
    if (N < 0) or (N > 500) then Exit('FEHLER: dither_strom 0..500 mA');
    FCtrl.Globals.DitherStrom := N;
  end
  else if AName = 'ramp_vorab' then
  begin
    if (N < 0) or (N > 255) then Exit('FEHLER: ramp_vorab 0..255');
    FCtrl.Globals.RampVorab := N;
  end
  else if AName = 'ramp_steig' then
  begin
    if (N < 4) or (N > 300) then Exit('FEHLER: ramp_steig 4..300');
    FCtrl.Globals.RampSteig := N;
  end
  else if AName = 'fenster' then
  begin
    if (N < 0) or (N > 255) then Exit('FEHLER: fenster 0..255');
    FCtrl.Globals.Fenster := N;
  end
  else
    Exit('FEHLER: unbekannter Name: ' + AName);
  SyncCtrlToUI;
  Result := Format('OK: %s = %d', [AName, N]);
end;

function TframeSteuerung.RemoteStatusLines: string;
const
  JN: array[Boolean] of string = ('nein', 'ja');
var
  Datei, Rampe: string;
begin
  if FCtrl = nil then Exit('');
  Datei := FLoadedFile;
  if Datei = '' then Datei := '-';
  if FCtrl.Globals.RampFahrt then Rampe := 'EIN' else Rampe := 'AUS';
  Result := Format('  Hardware  : %s   Datei: %s' + LineEnding +
    '  Rampe     : %s  Steigung=%d  Vorab=%d' + LineEnding +
    '  Senden    : %s',
    [JN[FCtrl.RealHardware], Datei, Rampe, FCtrl.Globals.RampSteig,
     FCtrl.Globals.RampVorab, FLblSendStatus.Caption]);
end;

// Absichtlich leer. Mit gesetzten Ereignissen öffnete und schloss der Datei-Dialog
// sofort; ohne sie dauerte die Rückkehr nach dem Bestätigen mehrere Sekunden.
// Ursache nicht geklärt – die Zuweisung nicht entfernen.
procedure TframeSteuerung.DlgShow(Sender: TObject);
begin
end;

procedure TframeSteuerung.DlgSelChange(Sender: TObject);
begin
end;

procedure TframeSteuerung.DlgCanClose(Sender: TObject; var CanClose: Boolean);
begin
end;

procedure TframeSteuerung.EvtLoad(Sender: TObject);
var
  Dlg: TOpenDialog;
  Err: string;
begin
  if FCtrl = nil then Exit;
  Dlg := TOpenDialog.Create(nil);
  try
    Dlg.Filter     := PARAM_FILE_FILTER;
    Dlg.DefaultExt := 'blz';
    Dlg.OnShow            := @DlgShow;
    Dlg.OnSelectionChange := @DlgSelChange;
    Dlg.OnCanClose        := @DlgCanClose;
    if ExecuteFileDialog(Dlg) then
    begin
      if SameText(ExtractFileExt(Dlg.FileName), '.ini') then
        FCtrl.LoadFromIni(Dlg.FileName, Format('Controller%d', [FUnitIdx + 1]))
      else
      begin
        Err := LoadBlzFile(Dlg.FileName, FCtrl);
        if Err <> '' then ShowMessage(Err);
      end;
      SyncCtrlToUI;
      SetLoadedFile(ExtractFileName(Dlg.FileName));
    end;
  finally
    Dlg.Free;
  end;
end;

// Standardwerte in die Steuerung übernehmen (nur im Programm; zur Anlage geht es erst mit „Senden“).
// Sollwerte und Quellen (EEPROM/JUMPER/POTI) bleiben unverändert.
procedure TframeSteuerung.EvtDefaults(Sender: TObject);
var
  I: Integer;
begin
  if FCtrl = nil then Exit;
  for I := 0 to 2 do
  begin
    FCtrl.Channels[I].Kp := 2.0;
    FCtrl.Channels[I].Tn := 1.8;
  end;
  FCtrl.Globals.DitherFreq  := 43;
  FCtrl.Globals.DitherStrom := 133;
  FCtrl.Globals.RampVorab   := 50;
  FCtrl.Globals.RampSteig   := 60;
  FCtrl.Globals.RampFahrt   := True;
  FCtrl.Globals.Fenster     := 1;
  SyncCtrlToUI;
  FLblSendStatus.Font.Color := clNavy;
  FLblSendStatus.Caption := 'Standardwerte eingetragen – zum Übernehmen „Senden“.';
end;

procedure TframeSteuerung.EvtSave(Sender: TObject);
var
  Dlg: TSaveDialog;
  Err: string;
begin
  if FCtrl = nil then Exit;
  SyncParamsToCtrl;
  Dlg := TSaveDialog.Create(nil);
  try
    Dlg.Filter     := PARAM_FILE_FILTER;
    Dlg.DefaultExt := 'blz';
    Dlg.OnShow            := @DlgShow;
    Dlg.OnSelectionChange := @DlgSelChange;
    Dlg.OnCanClose        := @DlgCanClose;
    if ExecuteFileDialog(Dlg) then
    begin
      if SameText(ExtractFileExt(Dlg.FileName), '.ini') then
        FCtrl.SaveToIni(Dlg.FileName, Format('Controller%d', [FUnitIdx + 1]))
      else
      begin
        Err := SaveBlzFile(Dlg.FileName, FCtrl, FSerial.Trailer1, FSerial.Trailer2);
        if Err <> '' then ShowMessage(Err);
      end;
      if Err = '' then SetLoadedFile(ExtractFileName(Dlg.FileName));
    end;
  finally
    Dlg.Free;
  end;
end;

procedure TframeSteuerung.EvtSwMode(Sender: TObject);
begin
  if FCtrl <> nil then
    FCtrl.SwMode := FChkSwMode.Checked;
  UpdateSollFieldStates;
end;

// Nach einem Reset gelten evtl. andere Werte in der Steuerung: Parameter neu einlesen,
// kurz nach dem Reset (die Steuerung braucht einen Moment), bei Fehlschlag mit Wiederholung.
procedure TframeSteuerung.ScheduleReRead;
begin
  FReReadTry := 0;
  FReReadDue := Now + 1.5 / 86400;
end;

procedure TframeSteuerung.DoReRead;
begin
  FReReadDue := 0;
  if (FCtrl = nil) or (not FCtrl.RealHardware) then Exit;
  Inc(FReReadTry);
  if FSerial.ReadParams(FCtrl) then
  begin
    SyncCtrlToUI;
    FLblSendStatus.Font.Color := clNavy;
    FLblSendStatus.Caption := 'Nach Reset neu eingelesen um ' + FormatDateTime('hh:nn:ss', Now) + '.';
  end
  else if FReReadTry < 4 then
    FReReadDue := Now + 1.5 / 86400
  else
  begin
    FLblSendStatus.Font.Color := clStatusFehler;
    FLblSendStatus.Caption := 'Nach Reset: Lesen fehlgeschlagen (' + FSerial.LastError + ')';
  end;
end;

// ── Timer / Live-Polling ──────────────────────────────────────────────────────

procedure TframeSteuerung.TimerTick;
begin
  if FCtrl = nil then Exit;
  PollConnect;
  if FCtrl.RealHardware then
  begin
    if (FReReadDue > 0) and (Now >= FReReadDue) and not FSerial.SendPending then
      DoReRead;      // nach Reset: Parameter neu einlesen
    // Sendet die Steuerung gültige Daten, startet das Auslesen von selbst (z. B. nach einem Reset
    // oder nach behobener Störung) – außer der Nutzer hat es ausdrücklich pausiert
    if FCtrl.AutoRun and (not FCtrl.Running) and FCtrl.CommOk and (not FCtrl.Failure) and
       (not FSerial.SendPending) and (FReReadDue = 0) and (FConnectJob = nil) then
      FCtrl.StartRun;
    if FSerial.SendPending then
      PollSendTick   // solange eine Übertragung läuft, kein normales Live-Polling
    else
      PollLive;
    if ((FCtrl.Failure and (FCtrl.FailureCause in [fcKabelbruch1..fcEntlueftet])) or FSerial.DeviceBusy) and
       (not FSerial.SendPending) and (Now >= FRecoverDue) then
      TryRecover;
  end
  else
    FCtrl.Step;  // Simulationsmodus (auch für per Remote-Befehl "verbundene" Steuerungen)
end;

// Nicht-blockierender Sende-Fortschritt, einmal pro Timer-Tick aufgerufen,
// solange FSerial.SendPending. PollSend sendet selbst höchstens alle
// BILZ_RETRY_COOLDOWN_MS, also ist ein Aufruf pro 500ms-Tick unkritisch.
procedure TframeSteuerung.PollSendTick;
var
  Chk: string;
begin
  case FSerial.PollSend of
    sprSuccess:
    begin
      FBtnCancelSend.Visible := False;
      if FSerial.ReadParams(FCtrl) then
      begin
        SyncCtrlToUI;
        Chk := FSerial.VerifyReadBack;   // sind die gesendeten Werte wirklich angekommen?
        if Chk = '' then
        begin
          FLblSendStatus.Font.Color := clNavy;
          FLblSendStatus.Caption := 'Übertragen und bestätigt.';
        end
        else
        begin
          FLblSendStatus.Font.Color := clStatusFehler;
          FLblSendStatus.Caption := 'Übertragen, aber Rücklesen weicht ab: ' + Chk;
        end;
      end
      else
        FLblSendStatus.Caption :=
          'Gesendet, aber Rücklesen fehlgeschlagen: ' + FSerial.LastError;
    end;
    sprSendError:
    begin
      FBtnCancelSend.Visible := False;
      FLblSendStatus.Caption := 'Sendefehler: ' + FSerial.LastError;
    end;
    sprWaiting:
      FLblSendStatus.Caption := Format(
        'Warte auf Steuerung... (%ds)', [FSerial.PendingElapsedSec]);
  end;
end;

function TframeSteuerung.PushToHardware(out AError: string): Boolean;
begin
  AError := '';
  Result := (FCtrl <> nil) and FCtrl.RealHardware and FSerial.PrepareSend(FCtrl);
  if not Result then
    AError := FSerial.LastError
  else
  begin
    FLblSendStatus.Caption := 'Sende...';
    FBtnCancelSend.Visible := True;
  end;
end;

function TframeSteuerung.SendBusy: Boolean;
begin
  Result := (FCtrl <> nil) and FCtrl.RealHardware and FSerial.SendPending;
end;

// Eine von der Steuerung gemeldete Störung (Druck, Kabelbruch …) still weiter beobachten:
// antwortet sie wieder mit einem gültigen Parameterblock, ist die Störung behoben –
// ohne Reset, nur durch Lesen.
procedure TframeSteuerung.TryRecover;
begin
  FRecoverDue := Now + 3 / 86400;
  if not FSerial.ReadParams(FCtrl) then
  begin
    if FSerial.DeviceBusy then
    begin
      FLblSendStatus.Font.Color := clNavy;
      FLblSendStatus.Caption := 'Steuerung läuft an – Parameter noch nicht gültig, Senden gesperrt … (' +
        FormatDateTime('hh:nn:ss', Now) + ')';
    end;
    Exit;
  end;
  FCtrl.SetFailure(fcNone);
  FCtrl.LiveValid := False;
  SyncCtrlToUI;
  FLblSendStatus.Font.Color := clNavy;
  FLblSendStatus.Caption := 'Steuerung bereit – Parameter eingelesen um ' + FormatDateTime('hh:nn:ss', Now) + '.';
end;

procedure TframeSteuerung.PollLive;
begin
  if not FCtrl.Connected then Exit;

  if not FCtrl.Running then
  begin
    FCtrl.UpdateStatusFromIst;  // Status/Trend weiterführen, aber keine neue Abfrage
    Exit;
  end;

  if FSerial.ReadLive(FCtrl) then
  begin
    FCtrl.LiveValid := True;
    FCtrl.UpdateStatusFromIst;
  end
  else
  begin
    // Keine Antwort mehr von der Hardware – entspricht "Kommunikationsfehler"
    // aus dem Service-Handbuch (nur per Reset zu beheben). Meldet die Steuerung dagegen
    // selbst eine Störung, hat ReadLive den Fehlerzustand mit der echten Ursache schon gesetzt.
    if FSerial.LastFault = 0 then
      FCtrl.SetFailure(fcKommunikation);
    FCtrl.UpdateStatusFromIst;
  end;
end;

procedure TframeSteuerung.EvtOffset(Sender: TObject);
var
  I: Integer;
  Err: string;
begin
  if FCtrl = nil then Exit;
  if MessageDlg(
      'Istwert aller 3 Kanäle um 150 Dig erhöhen?' + LineEnding +
      'Steuerung ' + IntToStr(FUnitIdx + 1),
      mtConfirmation, [mbYes, mbNo], 0) <> mrYes then Exit;
  for I := 0 to 2 do
  begin
    FSeSoll[I].Value        := Round(FCtrl.Channels[I].Ist) + 150;
    FCtrl.Channels[I].Soll := FSeSoll[I].Value;  // auf 0..990 geklemmten Wert übernehmen
  end;

  // Neue Sollwerte müssen an die Hardware übertragen werden, sonst bleibt es
  // bei einer reinen Software-Anzeige ohne Wirkung auf die Luftfedern.
  if FCtrl.RealHardware then
    if not PushToHardware(Err) then
      ShowMessage('Senden an Hardware fehlgeschlagen: ' + Err);
end;

end.
