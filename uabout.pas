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
    'Quelltext: Wer dieses Programm erhält, kann den vollständigen Quelltext beim Urheber (JaKSo) anfordern.';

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

function AddText(AForm: TForm; const AText: string; ATop: Integer; ASize: Integer;
  AStyle: TFontStyles): TLabel;
begin
  Result := TLabel.Create(AForm);
  Result.Parent    := AForm;
  Result.WordWrap  := True;
  Result.AutoSize  := True;
  Result.Left      := 16;
  Result.Top       := ATop;
  Result.Width     := AForm.ClientWidth - 32;
  Result.Anchors   := [akLeft, akTop, akRight];
  Result.Font.Size := ASize;
  Result.Font.Style := AStyle;
  Result.Caption   := AText;
end;

procedure ShowAbout(const AVersion: string);
var
  F:    TForm;
  Img:  TImage;
  Lbl:  TLabel;
  Memo: TMemo;
  Bot:  TPanel;
  Btn:  TButton;
  Y:    Integer;
begin
  F := TForm.CreateNew(Application);
  try
    F.Caption     := 'Info und Lizenz';
    F.BorderStyle := bsSizeable;
    F.Position    := poScreenCenter;
    F.ClientWidth  := 640;
    F.ClientHeight := 600;
    F.Constraints.MinWidth  := 480;
    F.Constraints.MinHeight := 420;

    Bot := TPanel.Create(F);
    Bot.Parent     := F;
    Bot.Align      := alBottom;
    Bot.Height     := 44;
    Bot.BevelOuter := bvNone;
    Btn := TButton.Create(F);
    Btn.Parent      := Bot;
    Btn.Caption     := 'Schließen';
    Btn.ModalResult := mrOk;
    Btn.Default     := True;
    Btn.Cancel      := True;
    Btn.SetBounds(F.ClientWidth - 116, 8, 100, 28);
    Btn.Anchors     := [akTop, akRight];

    Img := TImage.Create(F);
    Img.Parent := F;
    Img.SetBounds(16, 14, 48, 48);
    LoadLogo(Img, 0);

    Lbl := AddText(F, 'VibroAdjust', 12, 16, [fsBold]);
    Lbl.Left := 76;
    Lbl := AddText(F, 'Version ' + AVersion + '  ·  © 2026 JaKSo', 40, 9, []);
    Lbl.Left := 76;

    Y := 76;
    Lbl := AddText(F, ABOUT_NOTICE, Y, 9, []);
    Y := Lbl.Top + Lbl.Height + 8;
    Lbl := AddText(F, ABOUT_SOURCE, Y, 9, []);
    Y := Lbl.Top + Lbl.Height + 8;
    Lbl := AddText(F, ABOUT_HINT, Y, 9, []);
    Y := Lbl.Top + Lbl.Height + 12;

    Memo := TMemo.Create(F);
    Memo.Parent     := F;
    Memo.SetBounds(16, Y, F.ClientWidth - 32, F.ClientHeight - Bot.Height - Y - 8);
    Memo.Anchors    := [akLeft, akTop, akRight, akBottom];
    Memo.ReadOnly   := True;
    Memo.ScrollBars := ssAutoVertical;
    Memo.WordWrap   := True;
    Memo.Font.Name  := 'Courier New';
    Memo.Font.Size  := 9;
    Memo.Text       := LicenseText;
    Memo.SelStart   := 0;

    F.ShowModal;
  finally
    F.Free;
  end;
end;

end.
