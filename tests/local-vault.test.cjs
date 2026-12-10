const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const root = path.resolve(__dirname, '..');
const cargo = fs.readFileSync(path.join(root, 'MedBeri/desktop/src-tauri/Cargo.toml'), 'utf8');
const rust = fs.readFileSync(path.join(root, 'MedBeri/desktop/src-tauri/src/main.rs'), 'utf8');
const config = JSON.parse(fs.readFileSync(path.join(root, 'MedBeri/desktop/src-tauri/tauri.conf.json'), 'utf8'));
const demo = fs.readFileSync(path.join(root, 'MedBeri/warehouse-prototype/demo.html'), 'utf8');
const desktopBuild = fs.readFileSync(path.join(root, 'MedBeri/desktop/scripts/build.js'), 'utf8');
const desktopPackage = JSON.parse(fs.readFileSync(path.join(root, 'MedBeri/desktop/package.json'), 'utf8'));

test('Windows bundle includes only the offline local workspace, not cloud pages', () => {
  assert.equal(config.build.frontendDist, '../frontend-dist');
  assert.ok(!desktopPackage.dependencies['@supabase/supabase-js']);
  assert.equal(desktopPackage.dependencies.xlsx, 'https://cdn.sheetjs.com/xlsx-0.20.3/xlsx-0.20.3.tgz');
  assert.ok(desktopBuild.includes('const frontendDist = path.join(desktopRoot, "frontend-dist")'));
  assert.ok(desktopBuild.includes('fs.copyFileSync(xlsxSource, path.join(vendorRoot, "xlsx.full.min.js"))'));
  assert.ok(!desktopBuild.includes('supabase-config.js'));
  assert.ok(!desktopBuild.includes('supabase-js'));
  const isolated = demo
    .replace(/@import url\(['"]https:\/\/fonts\.googleapis\.com\/[^;]+;\s*/g, '')
    .replace(/<script>if\(!window\.XLSX\)\{document\.write\([\s\S]*?\)\}<\/script>/g, '');
  assert.ok(!/https?:\/\/|supabase|cdn\.jsdelivr|fonts\.googleapis/i.test(isolated));
});

test('Windows desktop starts in the standalone local workspace', () => {
  assert.equal(config.app.windows[0].url, 'demo.html');
  assert.equal(config.app.withGlobalTauri, true);
  assert.ok(demo.includes('const isDesktop=!!(window.__TAURI__'));
  assert.ok(demo.includes('tauriInvoke("vault_read")'));
  assert.ok(demo.includes('tauriInvoke("vault_write",{payload:snapshot})'));
  assert.ok(demo.includes('if(!isDesktop&&!db.demoHrSeeded)'));
});

test('local database is encrypted before it is written to SQLite', () => {
  assert.ok(cargo.includes('aes-gcm'));
  assert.ok(cargo.includes('argon2'));
  assert.ok(cargo.includes('rusqlite'));
  assert.ok(rust.includes('Algorithm::Argon2id'));
  assert.ok(rust.includes('Aes256Gcm'));
  assert.ok(rust.includes('PRAGMA secure_delete=ON'));
  assert.ok(rust.includes('CREATE TABLE IF NOT EXISTS vault_data'));
  assert.ok(rust.includes('const MAX_PAYLOAD_BYTES: usize = 128 * 1024 * 1024;'));
  assert.ok(demo.includes('file.size>128*1024*1024'));
  assert.ok(rust.includes('encrypt(&key, payload.as_bytes(), DATA_AAD)'));
  assert.ok(rust.includes('ciphertext BLOB NOT NULL'));
  assert.ok(rust.includes('vault_lock'));
  assert.ok(rust.includes('fn vault_restore'));
  assert.ok(rust.includes('Пароль не подходит к выбранной резервной копии'));
  assert.ok(rust.includes('key.zeroize()'));
});

test('employee profiles include HR identity data and encrypted desktop attachments', () => {
  for (const field of ['personnelNo', 'birthDate', 'citizenship', 'birthPlace', 'maritalStatus', 'snils', 'inn', 'passportSeries', 'passportNumber', 'passportIssuedBy', 'passportIssueDate', 'passportDivisionCode', 'registrationAddress', 'residenceAddress', 'employmentType', 'hireDate', 'dismissalDate', 'emergencyContactPhone']) {
    assert.ok(demo.includes('name="' + field + '"'), 'missing employee field: ' + field);
  }
  assert.ok(demo.includes('file.size>5*1024*1024'));
  assert.ok(demo.includes('20*1024*1024'));
  assert.ok(demo.includes('downloadEmployeeDocument'));
  assert.ok(demo.includes('removeEmployeeDocument'));
});

test('local vault requires its own password and supports encrypted backups', () => {
  assert.ok(rust.includes('password.chars().count() < 12'));
  assert.ok(demo.includes('vault_initialize'));
  assert.ok(demo.includes('vault_unlock'));
  assert.ok(demo.includes('vault_backup'));
  assert.ok(demo.includes('vault_restore'));
  assert.ok(demo.includes('Восстановить локальную базу'));
  assert.ok(demo.includes('medberi-local-vault-'));
  assert.ok(demo.includes('Пароль локальной базы'));
  assert.ok(demo.includes('Резервная копия сохранена'));
});

test('daily timesheets preserve earlier monthly totals and calculate daily work hours', () => {
  assert.ok(demo.includes('function timesheet(selectedMonth)'));
  assert.ok(demo.includes('function editTimesheet(id,selectedMonth)'));
  assert.ok(demo.includes('status==="worked"'));
  assert.ok(demo.includes('const legacyHours=savedDays.length?(Number(t.legacyHours)||0):(Number(t.hours)||0)'));
  assert.ok(demo.includes('legacyHours,bonus:Number(formValues.bonus)||0'));
  assert.ok(demo.includes('function exportTimesheetXlsx(month)'));
});

test('HR bonuses and allowances flow into payroll as separate components', () => {
  assert.ok(demo.includes('const eventBonus=db.hrEvents.filter'));
  assert.ok(demo.includes('["Премия","Доплата"].includes(x.type)'));
  assert.ok(demo.includes('timesheetBonus,eventBonus,gross'));
  assert.ok(demo.includes('Премии / доплаты из кадровых событий'));
  assert.ok(demo.includes('p.eventBonus||0'));
  assert.ok(demo.includes('НДФЛ, страховые взносы, отпускные, больничные'));
});

test('employee weekly schedules prefill timesheet workdays', () => {
  for (const field of ['workdays', 'dailyHours', 'shiftStart', 'shiftEnd']) {
    assert.ok(demo.includes('name="' + field + '"') || demo.includes('name="' + field + '":'), 'missing schedule field ' + field);
  }
  assert.ok(demo.includes('const scheduledDays=Array.isArray(e.workdays)?e.workdays:[1,2,3,4,5]'));
  assert.ok(demo.includes('const isScheduledWorkday=scheduledDays.includes(weekdayNumber)'));
  assert.ok(demo.includes('(isScheduledWorkday?"unmarked":"weekend")'));
});

test('confirmed absences are suggested in the daily timesheet', () => {
  assert.ok(demo.includes('const linkedAbsence=saved.status?null:db.absences.find'));
  assert.ok(demo.includes('a.status==="Подтверждено"'));
  assert.ok(demo.includes('absenceType.includes("больнич")'));
  assert.ok(demo.includes('["unmarked","Не отмечено"]'));
});

test('employee work and pay changes are appended to dated employment history', () => {
  assert.ok(demo.includes('name="termsEffectiveFrom"'));
  assert.ok(demo.includes('name="termsReason"'));
  assert.ok(demo.includes('const termsHistory=Array.isArray(e.employmentHistory)'));
  assert.ok(demo.includes('const termsChanged=!id||JSON.stringify(currentTerms)!==JSON.stringify(nextTerms)'));
  assert.ok(demo.includes('effectiveFrom:termsEffectiveFrom'));
  assert.ok(demo.includes('sameDateIndex>=0'));
  assert.ok(demo.includes('e.employmentHistory=termsHistory'));
  assert.ok(demo.includes('История условий работы и оплаты'));
});

test('employee family member details are persisted as structured records', () => {
  assert.ok(demo.includes('familyMembers'));
  assert.ok(demo.includes('name="familyText"'));
  assert.ok(demo.includes('dependent:/^(да|yes|true|1)$/i'));
});

test('browser demo remains separate from the desktop vault', () => {
  assert.ok(demo.includes('DEMO_LOGIN="demo"'));
  assert.ok(demo.includes('DEMO_PASSWORD="MedberiDemo2026!"'));
  assert.ok(demo.includes('localStorage.setItem("mb-warehouse-prototype-v2"'));
  assert.ok(demo.includes('sessionStorage.setItem("mb-demo-auth-v1","ok")'));
});
