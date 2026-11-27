// ตั้งค่าการเชื่อมต่อ Supabase
// ถ้าเว้นว่างไว้ทั้งสองค่า เกมจะเปิดเป็น "โหมดทดลอง" (ข้อมูลอยู่ในเบราว์เซอร์เครื่องเดียว)
// คัดลอกค่าจาก Supabase › Project Settings › API (หรือปุ่ม Connect)
window.GAME_CONFIG = {
  SUPABASE_URL: "",        // เช่น "https://abcdefghijkl.supabase.co"
  SUPABASE_ANON_KEY: ""    // คีย์ "anon public" (หรือ publishable key) — ห้ามใช้ service_role
};
