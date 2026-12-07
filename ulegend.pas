unit ulegend;
// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 JaKSo – siehe LICENSE

// Legende der Statusfarben (Kanal-Chips und Balken): grün = nivelliert, orange = grenzwertig,
// rot = außerhalb des Fensters, grau = keine Messung. Wird unten im Hauptfenster und in der
// Ausrichten-Ansicht gezeigt, damit die Chips ohne Beschriftung auskommen.

{$mode objfpc}{$H+}

interface

uses
  Classes, Controls, StdCtrls, ExtCtrls, Graphics, Forms,
  ucontroller;

// Legt Farbquadrate mit Text in AParent an (ab ALeft/ATop, eine Zeile); liefert die Gesamtbreite.
function BuildStatusLegend(AOwner: TComponent; AParent: TWinControl; ALeft, ATop: Integer): Integer;

implementation

function BuildStatusLegend(AOwner: TComponent; AParent: TWinControl; ALeft, ATop: Integer): Integer;
type
  TItem = record
    Col: TColor;
    Txt: string;
  end;
const
  N = 4;
var
  Items: array[0..N - 1] of TItem;
  I, X, TW: Integer;
  Sh: TShape;
  L: TLabel;
  Bmp: TBitmap;
begin
  Bmp := TBitmap.Create;
  Bmp.Canvas.Font.Name := Screen.SystemFont.Name;
  Items[0].Col := clStatusOK;      Items[0].Txt := 'nivelliert (im Fenster)';
  Items[1].Col := clStatusWarnung; Items[1].Txt := 'grenzwertig (Rand des Fensters)';
  Items[2].Col := clStatusFehler;  Items[2].Txt := 'außerhalb des Fensters';
  Items[3].Col := clStatusInaktiv; Items[3].Txt := 'keine Messung';
  X := ALeft;
  for I := 0 to N - 1 do
  begin
    Sh := TShape.Create(AOwner);
    Sh.Parent := AParent;
    Sh.Shape  := stRoundRect;
    Sh.SetBounds(X, ATop + 3, 14, 14);
    Sh.Brush.Color := Items[I].Col;
    Sh.Pen.Color   := clDkGray;

    L := TLabel.Create(AOwner);
    L.Parent   := AParent;
    L.AutoSize := True;
    L.Caption  := Items[I].Txt;
    L.Font.Size := 8;
    L.Font.Color := clGray;
    L.SetBounds(X + 19, ATop + 2, L.Width, L.Height);
    // Textbreite über eine eigene Zeichenfläche messen: Die Canvas des Labels braucht ein
    // Fenster-Handle, das beim Aufbau des Frames noch nicht existiert
    Bmp.Canvas.Font.Size := 8;
    TW := Bmp.Canvas.TextWidth(Items[I].Txt);
    X := X + 19 + TW + 22;
  end;
  Bmp.Free;
  Result := X - ALeft;
end;

end.
