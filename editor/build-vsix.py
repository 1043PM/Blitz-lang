#!/usr/bin/env python3
"""Package editor/blitz-vscode into a distributable .vsix (an OPC zip).

No dependency on `vsce`, `npm`, or the `zip` binary — a .vsix is just a ZIP
with an `extension/` payload plus two OPC metadata files. Run from anywhere:

    python3 editor/build-vsix.py

Produces editor/blitz-lang-<version>.vsix.
"""
import json
import os
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, "blitz-vscode")

pkg = json.load(open(os.path.join(SRC, "package.json")))
name = pkg["name"]
version = pkg["version"]
publisher = pkg["publisher"]
display = pkg.get("displayName", name)
desc = pkg.get("description", "")
engine = pkg["engines"]["vscode"]

out = os.path.join(HERE, f"{name}-{version}.vsix")

VSIXMANIFEST = f"""<?xml version="1.0" encoding="utf-8"?>
<PackageManifest Version="2.0.0" xmlns="http://schemas.microsoft.com/developer/vsx-schema/2011" xmlns:d="http://schemas.microsoft.com/developer/vsx-schema-design/2011">
  <Metadata>
    <Identity Language="en-US" Id="{name}" Version="{version}" Publisher="{publisher}" />
    <DisplayName>{display}</DisplayName>
    <Description xml:space="preserve">{desc}</Description>
    <Tags>blitz,blz,programming languages</Tags>
    <Categories>Programming Languages</Categories>
    <GalleryFlags>Public</GalleryFlags>
    <Properties>
      <Property Id="Microsoft.VisualStudio.Code.Engine" Value="{engine}" />
      <Property Id="Microsoft.VisualStudio.Code.ExtensionKind" Value="workspace" />
    </Properties>
  </Metadata>
  <Installation>
    <InstallationTarget Id="Microsoft.VisualStudio.Code" />
  </Installation>
  <Dependencies />
  <Assets>
    <Asset Type="Microsoft.VisualStudio.Code.Manifest" Path="extension/package.json" Addressable="true" />
  </Assets>
</PackageManifest>
"""

CONTENT_TYPES = """<?xml version="1.0" encoding="utf-8"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="json" ContentType="application/json" />
  <Default Extension="md" ContentType="text/markdown" />
  <Default Extension="vsixmanifest" ContentType="text/xml" />
</Types>
"""

# Files from the extension folder, packed under an `extension/` prefix.
payload = [
    "package.json",
    "language-configuration.json",
    "README.md",
    os.path.join("syntaxes", "blitz.tmLanguage.json"),
]

with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
    z.writestr("extension.vsixmanifest", VSIXMANIFEST)
    z.writestr("[Content_Types].xml", CONTENT_TYPES)
    for rel in payload:
        z.write(os.path.join(SRC, rel), "extension/" + rel.replace(os.sep, "/"))

print(f"Built {out}")
