# -*- coding: utf-8 -*-
"""Erzeugt ulicense.pas (eingebetteter Lizenztext) aus LICENSE und THIRD_PARTY_NOTICES.txt im Projektordner.

Aufruf (aus dem Projektordner):  python tools\gen_license.py
Das Programm zeigt den Text im Info-Fenster an, damit die exe allein weitergegeben werden kann.
"""
import os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def read(name):
    text = open(os.path.join(ROOT, name), encoding="utf-8").read()
    return text.replace("\r\n", "\n").rstrip("\n")


lines = (read("LICENSE") + "\n\n" + "=" * 78 + "\n\n" + read("THIRD_PARTY_NOTICES.txt")).split("\n")

body = ",\n".join("    '" + l.rstrip().replace("'", "''") + "'" for l in lines)
src = """unit ulicense;
// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 JaKSo – siehe LICENSE

// Eingebetteter Lizenztext (GNU General Public License, Version 3) und Hinweise zu Komponenten von Dritten.
// Erzeugt von tools\gen_license.py aus LICENSE und THIRD_PARTY_NOTICES.txt - nicht von Hand ändern.

{$mode objfpc}{$H+}

interface

// Der vollständige Text, Zeilen durch LineEnding getrennt
function LicenseText: string;

implementation

const
  LICENSE_LINES: array[0..%d] of string = (
%s
  );

function LicenseText: string;
var
  I: Integer;
begin
  Result := '';
  for I := Low(LICENSE_LINES) to High(LICENSE_LINES) do
    Result := Result + LICENSE_LINES[I] + LineEnding;
end;

end.
""" % (len(lines) - 1, body)

with open(os.path.join(ROOT, "ulicense.pas"), "w", encoding="utf-8", newline="\r\n") as f:
    f.write(src)
print("ulicense.pas:", len(lines), "Zeilen")
