# Grabbit for iPhone

Native iPhone app for importing, capturing, organizing, and annotating screenshots and screen recordings. This folder is separate from the Mac app.

## Open

Open `Grabbit.xcodeproj` in Xcode, or open this folder in Cursor. Run the **Grabbit** scheme on an iPhone or simulator (iOS 26).

## What it includes

- Library of screenshots and videos, grouped by project
- Import from Photos and Files, camera stills, the share sheet, and a Control Center screen recording
- Auto Organize (Apple Foundation Models, optional Gemini key, OCR fallback). Suggestions are reviewed before anything moves
- Screenshot tools: Select, Spotlight, Crop, Text, Stickers
- Video tools: Select, Zoom, Text, with a timeline and an exported `(annotated).mp4`

Captures live in the shared app-group folder `Captures`. The share extension and broadcast upload extension drop files in `Captures/Inbox`, and the app files them on the next launch.

Screen recording uses the system broadcast picker (the record button). Turn on Mic in the capture bar before you start a recording if you want the microphone included.
