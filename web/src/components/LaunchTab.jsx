import React, { useEffect, useState } from 'react'
import { sendToLua, isBrowser } from '../utils/nui'
import VendorsModal from './VendorsModal'

// Спосіб запуску пресета: бос із телефону / NPC-замовник / автоспавн за розкладом.
// Автоспавн + пул точок (📍 у списку місій) = жива world-подія.
export default function LaunchTab({ data }) {
  const presets = data.presets || []
  const [pid, setPid] = useState(presets[0]?.id ?? null)
  const [cfg, setCfg] = useState(null)
  const [msg, setMsg] = useState('')
  const [vendorsOpen, setVendorsOpen] = useState(false)

  const load = async (id) => {
    if (id == null) return
    if (isBrowser) { setCfg({ start: { boss: true, npc: false, auto: false }, sched: { min_s: 3600, max_s: 7200, min_online: 20, max_concurrent: 1 }, launch_min_grade: 0 }); return }
    const p = await sendToLua('admin:getPreset', id)
    setCfg(p ? { start: p.start || {}, sched: p.sched || {}, launch_min_grade: p.launch_min_grade || 0 } : null)
  }
  useEffect(() => { load(pid) }, [pid])

  const save = async () => {
    if (isBrowser) { setMsg('Збережено (демо)'); return }
    const res = await sendToLua('admin:saveLaunch', { presetId: pid, start: cfg.start, sched: cfg.sched, launch_min_grade: cfg.launch_min_grade })
    setMsg(res?.ok ? 'Збережено ✓' : 'Помилка')
  }

  const setStart = (k, v) => setCfg((c) => ({ ...c, start: { ...c.start, [k]: v } }))
  const setSched = (k, v) => setCfg((c) => ({ ...c, sched: { ...c.sched, [k]: v } }))
  const gradeMode = (g) => g >= 999 ? 'boss' : g <= 0 ? 'anyone' : 'grade'

  const preview = () => {
    if (!cfg?.sched) return ''
    const avg = Math.round(((+cfg.sched.min_s || 3600) + (+cfg.sched.max_s || 7200)) / 2 / 60)
    return `у середньому кожні ~${avg} хв (за наявності ${cfg.sched.min_online || 0}+ онлайн і точок спавну)`
  }

  return (
    <div style={{ maxWidth: 720 }}>
      <div className="gm-toolbar">
        <span style={{ fontSize: 12, color: 'var(--muted)' }}>Місія:</span>
        <select className="gm-select" style={{ flex: 1 }} value={pid ?? ''} onChange={(e) => setPid(+e.target.value)}>
          {presets.map((p) => <option key={p.id} value={p.id}>{p.name} ({p.kind === 'world' ? 'подія' : 'фракційна'})</option>)}
        </select>
        {msg && <span style={{ fontSize: 12, color: 'var(--muted)' }}>{msg}</span>}
        <button className="gm-btn ghost" onClick={() => setVendorsOpen(true)}>🧍 Замовники</button>
        <button className="gm-btn primary" onClick={save} disabled={!cfg}>💾 Зберегти</button>
      </div>

      {!cfg ? <div className="placeholder-tab">Оберіть місію…</div> : (
        <>
          <div className="gm-section-title">Хто може брати завдання</div>
          <div className="gm-subgroup">
            <div className="gm-field">
              <label>Мінімальний ранг у фракції</label>
              <select className="gm-select"
                      value={gradeMode(cfg.launch_min_grade)}
                      onChange={(e) => {
                        const v = e.target.value
                        setCfg((c) => ({ ...c, launch_min_grade: v === 'anyone' ? 0 : v === 'boss' ? 999 : (c.launch_min_grade || 1) }))
                      }}>
                <option value="anyone">Будь-який учасник (прості завдання)</option>
                <option value="boss">Тільки глава / бос (складні завдання)</option>
                <option value="grade">За рангом грейду ≥ N</option>
              </select>
            </div>
            {gradeMode(cfg.launch_min_grade) === 'grade' && (
              <div className="gm-field">
                <label>Мін. ранг грейду (NameTeam-фракції та ESX-джоби)</label>
                <input type="number" min={1} max={50} className="gm-input" value={cfg.launch_min_grade}
                       onChange={(e) => setCfg((c) => ({ ...c, launch_min_grade: Math.max(1, +e.target.value || 1) }))} />
              </div>
            )}
            <div style={{ fontSize: 11, color: 'var(--muted)' }}>
              Грейди беруться з фракції гравця (NameTeam) або з ESX-джоба. «Тільки бос» —
              лише глава; «за рангом ≥ N» — учасники з грейдом від N (напр. «Бригадир»).
            </div>
          </div>

          <div className="gm-section-title">Способи запуску</div>
          <div className="gm-subgroup">
            <label className="gm-check">
              <input type="checkbox" checked={!!cfg.start.boss} onChange={(e) => setStart('boss', e.target.checked)} />
              📱 Бос фракції з телефону
            </label>
            <label className="gm-check" style={{ marginTop: 8 }}>
              <input type="checkbox" checked={!!cfg.start.npc} onChange={(e) => setStart('npc', e.target.checked)} />
              🧍 NPC-замовник на карті
            </label>
            <label className="gm-check" style={{ marginTop: 8 }}>
              <input type="checkbox" checked={!!cfg.start.auto} onChange={(e) => setStart('auto', e.target.checked)} />
              ⏱ Автоспавн за розкладом (world-подія)
            </label>
          </div>

          {cfg.start.auto && (
            <>
              <div className="gm-section-title">Розклад автоспавну</div>
              <div className="gm-settings-grid">
                <div className="gm-field">
                  <label>Інтервал мін (сек)</label>
                  <input type="number" min={60} className="gm-input" value={cfg.sched.min_s ?? 3600}
                         onChange={(e) => setSched('min_s', +e.target.value)} />
                </div>
                <div className="gm-field">
                  <label>Інтервал макс (сек)</label>
                  <input type="number" min={60} className="gm-input" value={cfg.sched.max_s ?? 7200}
                         onChange={(e) => setSched('max_s', +e.target.value)} />
                </div>
                <div className="gm-field">
                  <label>Мін. онлайн на сервері</label>
                  <input type="number" min={0} className="gm-input" value={cfg.sched.min_online ?? 0}
                         onChange={(e) => setSched('min_online', +e.target.value)} />
                </div>
                <div className="gm-field">
                  <label>Макс. одночасних цього пресету</label>
                  <input type="number" min={1} className="gm-input" value={cfg.sched.max_concurrent ?? 1}
                         onChange={(e) => setSched('max_concurrent', +e.target.value)} />
                </div>
              </div>
              <div className="gm-econ-hint">Превʼю: подія зʼявлятиметься {preview()}. Не забудьте додати точки спавну (📍 у списку місій) — без них авто-старт не спрацює.</div>
            </>
          )}
        </>
      )}

      {vendorsOpen && <VendorsModal presets={presets} onClose={() => setVendorsOpen(false)} />}
    </div>
  )
}
