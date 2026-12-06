# ตัวติดตั้ง Omron BP (Inno Setup 6)

- บิลด์: `ISCC.exe OmronBP.iss` ได้ไฟล์ `Output\OmronBP-Setup-1.0.0.exe`
- ติดตั้งแบบผู้ใช้เดียว ที่ `%LOCALAPPDATA%\Programs\OmronBP` ไม่ต้องใช้สิทธิ์แอดมิน
- ถ้าเครื่องไม่มี .NET 8 Desktop Runtime ตัวติดตั้งจะดาวน์โหลดจาก Microsoft และติดตั้งให้ (ขั้นนี้ต้องกดยืนยัน UAC)
- ติดตั้งเงียบ: `OmronBP-Setup-1.0.0.exe /VERYSILENT /SUPPRESSMSGBOXES`
- ถอนการติดตั้ง: Settings > Apps หรือ `unins000.exe`

