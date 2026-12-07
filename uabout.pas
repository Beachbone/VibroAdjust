unit uabout;
// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 JaKSo – siehe LICENSE

// Info-Fenster: Version, Urheber, Lizenzhinweis und der vollständige Lizenztext (GPL v3).
// Der Text steckt in der exe (ulicense.pas), damit die exe allein weitergegeben werden kann.

{$mode objfpc}{$H+}

interface

procedure ShowAbout(const AVersion: string);

implementation

uses
  Classes, SysUtils, Controls, Forms, StdCtrls, ExtCtrls, Graphics, ulicense, ulogos;

const
  ABOUT_SOURCE =
    'Quelltext: https://github.com/Beachbone/VibroAdjust';

  ABOUT_NOTICE =
    'Dieses Programm ist freie Software: Sie dürfen es unter den Bedingungen der GNU General Public ' +
    'License, Version 3 oder (nach Ihrer Wahl) einer späteren Version, weitergeben und ändern. ' +
    'Es wird ohne jede Gewährleistung verteilt, auch ohne die Zusicherung der Marktreife oder der ' +
    'Eignung für einen bestimmten Zweck. Der vollständige Lizenztext und die Hinweise zu eingebundenen Komponenten Dritter (Synapse, FlexiSwitch, Lazarus) stehen unten.';

  ABOUT_HINT =
    'VibroAdjust ist eine eigenständige Software zur Parametrierung und Beobachtung von ' +
    'BILZ-Schwingungsregelungen (Reglerkarte Festo NRK3-PI-24). Sie wird weder von BILZ noch von Festo ' +
    'entwickelt, geprüft oder freigegeben; die genannten Namen sind Marken ihrer Inhaber. ' +
    'Das Programm schreibt in echte Anlagen: Einsatz auf eigene Verantwortung.';

// Textabsatz über die ganze Breite, umbrochen; Align=alTop
function AddText(AParent: TWinControl; const AText: string): TLabel;
begin
  Result := TLabel.Create(AParent);
  Result.Parent    := AParent;
  Result.Align     := alTop;
  Result.WordWrap  := True;
  Result.AutoSize  := True;
  Result.BorderSpacing.Left   := 16;
  Result.BorderSpacing.Right  := 16;
  Result.BorderSpacing.Bottom := 8;
  Result.Caption   := AText;
end;

procedure ShowAbout(const AVersion: string);
var
  F:    TForm;
  Head: TPanel;
  Img:  TImage;
  Lbl:  TLabel;
  Memo: TMemo;
  Bot:  TPanel;
  Btn:  TButton;
begin
  F := TForm.CreateNew(Application);
  try
    F.Caption     := 'Info und Lizenz';
    F.BorderStyle := bsSizeable;
    F.Position    := poScreenCenter;
    F.ClientWidth  := 660;
    F.ClientHeight := 640;
    F.Constraints.MinWidth  := 480;
    F.Constraints.MinHeight := 420;

    // unten: Schließen-Knopf
    Bot := TPanel.Create(F);
    Bot.Parent     := F;
    Bot.Align      := alBottom;
    Bot.Height     := 48;
    Bot.BevelOuter := bvNone;
    Btn := TButton.Create(F);
    Btn.Parent      := Bot;
    Btn.Align       := alRight;
    Btn.Width       := 110;
    Btn.BorderSpacing.Around := 8;
    Btn.Caption     := 'Schließen';
    Btn.ModalResult := mrOk;
    Btn.Default     := True;
    Btn.Cancel      := True;

    Memo := TMemo.Create(F);
    Memo.Parent     := F;
    Memo.Align      := alClient;
    Memo.BorderSpacing.Left   := 16;
    Memo.BorderSpacing.Right  := 16;
    Memo.BorderSpacing.Bottom := 4;
    Memo.ReadOnly   := True;
    Memo.ScrollBars := ssAutoVertical;
    Memo.WordWrap   := True;
    Memo.Font.Name  := 'Courier New';
    Memo.Font.Size  := 9;
    Memo.Text       := LicenseText;
    Memo.SelStart   := 0;

    // alTop stapelt neu angelegte Elemente oberhalb der früheren: von unten nach oben anlegen
    AddText(F, ABOUT_HINT);
    AddText(F, ABOUT_SOURCE);
    AddText(F, ABOUT_NOTICE);

    // oben: Programmzeichen, Name und Version
    Head := TPanel.Create(F);
    Head.Parent     := F;
    Head.Align      := alTop;
    Head.Height     := 76;
    Head.BevelOuter := bvNone;
    Img := TImage.Create(F);
    Img.Parent := Head;
    Img.SetBounds(16, 14, 48, 48);
    LoadLogo(Img, 0);
    Lbl := TLabel.Create(F);
    Lbl.Parent     := Head;
    Lbl.Caption    := 'VibroAdjust';
    Lbl.Font.Size  := 16;
    Lbl.Font.Style := [fsBold];
    Lbl.SetBounds(76, 12, 300, 28);
    Lbl := TLabel.Create(F);
    Lbl.Parent     := Head;
    Lbl.Caption    := 'Version ' + AVersion + '  ·  © 2026 JaKSo';
    Lbl.SetBounds(76, 42, 400, 18);

    F.ShowModal;
  finally
    F.Free;
  end;
end;

end.
