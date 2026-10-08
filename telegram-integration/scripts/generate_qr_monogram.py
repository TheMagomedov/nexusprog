#!/usr/bin/env python3
"""Export the original Nexus N vector for the native QR card and share image."""
import json
from pathlib import Path
from reportlab.pdfgen import canvas

ROOT = Path(__file__).resolve().parents[2]
asset=ROOT/'telegram-ios/submodules/TelegramUI/Images.xcassets/Share/NexusQrIcon.imageset'
asset.mkdir(exist_ok=True)
(asset/'Contents.json').write_text(json.dumps({'images':[{'filename':'nexus-qr-n.pdf','idiom':'universal'}],
 'info':{'author':'Nexus','version':1}},indent=2)+'\n')
c=canvas.Canvas(str(asset/'nexus-qr-n.pdf'),pagesize=(512,512),invariant=1)
c.setStrokeColorRGB(1,1,1);c.setLineWidth(45);c.setLineCap(1);c.setLineJoin(1)
p=c.beginPath();p.moveTo(144,154);p.lineTo(164,362);p.lineTo(338,154);p.lineTo(358,362);c.drawPath(p);c.save()
(ROOT/'telegram-integration/assets/nexus-qr-n.svg').write_text(
 '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 512 512"><path d="M144 358 164 150 338 358 358 150" fill="none" stroke="white" stroke-width="45" stroke-linecap="round" stroke-linejoin="round"/></svg>\n')
print('Generated Nexus QR N: static PDF and editable SVG.')
