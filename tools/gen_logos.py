# -*- coding: utf-8 -*-
"""Erzeugt ulogos.pas (eingebettete PNG-Logos) aus images\\logo_app_128.png und images\\logo_jakso_128.png.

Aufruf (aus dem Projektordner):  python tools\\gen_logos.py
Die beiden PNG sind aus den Dateien in images\\ abgeleitet (Programmzeichen aus bilz-control-256.png,
JaKSo-Zeichen nach jakso-symbol-dunkel.svg, jeweils 128 x 128, mit Transparenz).
Das Programmsymbol (VibroAdjust.ico, nur BMP-Bilder - die LCL liest keine PNG-Bilder in .ico) erzeugt
tools\\make_ico.ps1.
"""
import os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def arr(name, path):
    data = open(path, "rb").read()
    lines = []
    for i in range(0, len(data), 24):
        lines.append("    " + ",".join("$%02X" % b for b in data[i:i + 24]))
    return "  %s: array[0..%d] of Byte = (\n%s\n  );\n" % (name, len(data) - 1, ",\n".join(lines))


src = """unit ulogos;
// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 JaKSo – siehe LICENSE

// Eingebettete Bilder (PNG): Programmzeichen (Messuhr) und JaKSo-Zeichen.
// Erzeugt von tools\\gen_logos.py aus images\\logo_app_128.png und images\\logo_jakso_128.png - das Programm
// braucht dadurch keine Bilddateien neben der exe. Nicht von Hand ändern.

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Graphics, ExtCtrls;

// Lädt ein eingebettetes Logo in ein TImage. AWhich: 0 = Programmzeichen, 1 = JaKSo-Zeichen
procedure LoadLogo(AImage: TImage; AWhich: Integer);

implementation

const
"""
src += arr("LOGO_APP", os.path.join(ROOT, "images", "logo_app_128.png"))
src += "\n"
src += arr("LOGO_JAKSO", os.path.join(ROOT, "images", "logo_jakso_128.png"))
src += """
procedure LoadLogo(AImage: TImage; AWhich: Integer);
var
  Ms: TMemoryStream;
  Png: TPortableNetworkGraphic;
begin
  Ms := TMemoryStream.Create;
  Png := TPortableNetworkGraphic.Create;
  try
    if AWhich = 0 then
      Ms.WriteBuffer(LOGO_APP[0], SizeOf(LOGO_APP))
    else
      Ms.WriteBuffer(LOGO_JAKSO[0], SizeOf(LOGO_JAKSO));
    Ms.Position := 0;
    Png.LoadFromStream(Ms);
    AImage.Picture.Assign(Png);
    AImage.Stretch := True;
    AImage.Proportional := True;
    AImage.Transparent := True;
  finally
    Png.Free;
    Ms.Free;
  end;
end;

end.
"""
open(os.path.join(ROOT, "ulogos.pas"), "w", encoding="utf-8").write(src)
print("ulogos.pas geschrieben")
