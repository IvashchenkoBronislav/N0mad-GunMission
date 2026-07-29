import React, { useEffect, useState } from 'react'
import { sendToLua, onNuiMessage, isBrowser } from '../utils/nui'

// Палітра + інспектор редактора. Клік «пензля» задає пензель і повертає до
// вільної камери. ЛКМ по поставленому обʼєкту у світі → вибір → тут інспектор.
const GEOMETRY = [
  { type: 'container', carrier: 'prop', label: 'Контейнер', model: 'prop_mil_crate_01', meta: 'охороняний лут (ціль)' },
  { type: 'container', carrier: 'vehicle', label: 'Транспорт з лутом', model: 'speedo', meta: 'багажник — ox_inventory' },
  { type: 'zone', label: 'Зона-ціль', meta: 'утримання / досягнення' },
  { type: 'prop', label: 'Проп', model: 'prop_boxpile_07d', meta: 'декор (без луту)' },
]

export default function EditorTab({ data }) {
  const combat = data.combat || []
  const lootTables = data.lootTables || [{ id: 'standard', label: 'Стандарт' }]
  const [lootTable, setLootTable] = useState(lootTables[0]?.id || 'standard')
  const [count, setCount] = useState(3)   // к-сть ворогів у групі
  const [wave, setWave] = useState(0)     // хвиля (0 = одразу, 1+ = у хвилі N)
  const [sel, setSel] = useState(null)    // вибраний обʼєкт (з gm:editor:selection)

  useEffect(() => {
    const off = onNuiMessage('gm:editor:selection', ({ data }) => setSel(data || null))
    return off
  }, [])

  const pick = async (brush) => {
    if (isBrowser) return
    let b = brush
    if (brush.type === 'container') b = { ...brush, lootTable }
    else if (brush.type === 'ped') b = { ...brush, count, wave }
    else if (brush.type === 'convoy') b = { ...brush, lootTable, escortProfile: 'gang', escortCount: 3 }
    else if (brush.type === 'airdrop') b = { ...brush, lootTable }
    else if (brush.type === 'heli') b = { ...brush, lootTable, escortProfile: 'merc', escortCount: 3 }
    await sendToLua('gm:editor:setBrush', b)
  }

  const save = () => !isBrowser && sendToLua('gm:editor:save')
  const exit = () => !isBrowser && sendToLua('gm:editor:exit')

  return (
    <div>
      <div className="gm-editor-note">
        Ви в редакторі: <b>вільна камера</b>, персонаж заморожений.
        <b> ЛКМ</b> — вибрати поставлений обʼєкт (нижче зʼявиться інспектор),
        <b> M</b> — палітра, <b>ENTER</b> — поставити, <b>Q/E</b> — поворот,
        <b> скрол</b> — дальність. Наприкінці — <b>Зберегти</b>.
      </div>

      <div className="gm-toolbar">
        <button className="gm-btn primary" onClick={save}>💾 Зберегти місію</button>
        <button className="gm-btn ghost" onClick={exit}>Вийти з редактора</button>
      </div>

      {sel && (
        <Inspector sel={sel} combat={combat} lootTables={lootTables} />
      )}

      <div className="gm-section-title">Вороги (бойові профілі)</div>
      <div style={{ display: 'flex', alignItems: 'center', gap: 10, marginBottom: 10 }}>
        <span style={{ fontSize: 12, color: 'var(--muted)' }}>К-сть у групі (на 4 гравців):</span>
        <input type="number" min={1} max={24} className="gm-input" style={{ width: 70 }}
               value={count} onChange={(e) => setCount(Math.max(1, Math.min(24, +e.target.value || 1)))} />
        <span style={{ fontSize: 12, color: 'var(--muted)' }}>Хвиля:</span>
        <input type="number" min={0} max={8} className="gm-input" style={{ width: 60 }} title="0 = одразу, 1+ = у хвилі N"
               value={wave} onChange={(e) => setWave(Math.max(0, Math.min(8, +e.target.value || 0)))} />
        <span style={{ fontSize: 11, color: 'var(--muted)' }}>{wave === 0 ? 'одразу' : `хвиля ${wave}`}</span>
      </div>
      <div className="gm-palette">
        {combat.map((c) => (
          <div key={c.id} className="gm-brush"
               onClick={() => pick({ type: 'ped', profile: c.id, model: defaultModel(c.id) })}>
            <div className="name">{c.label}</div>
            <div className="meta">профіль {c.id} · ×{count}</div>
          </div>
        ))}
      </div>

      <div className="gm-section-title">Геометрія й обʼєкти</div>
      <div style={{ display: 'flex', alignItems: 'center', gap: 10, marginBottom: 10 }}>
        <span style={{ fontSize: 12, color: 'var(--muted)' }}>Лут-таблиця контейнерів:</span>
        <select className="gm-select" style={{ width: 200 }} value={lootTable}
                onChange={(e) => setLootTable(e.target.value)}>
          {lootTables.map((t) => <option key={t.id} value={t.id}>{t.label}</option>)}
        </select>
      </div>
      <div className="gm-palette">
        {GEOMETRY.map((g, i) => (
          <div key={i} className="gm-brush" onClick={() => pick(g)}>
            <div className="name">{g.label}</div>
            <div className="meta">{g.meta}{g.type === 'container' ? ` · ${lootTable}` : ''}</div>
          </div>
        ))}
      </div>

      <div className="gm-section-title">Конвой (рухома world-подія)</div>
      <div className="gm-palette">
        <div className="gm-brush" onClick={() => pick({ type: 'convoy', carrier: 'vehicle', model: 'stockade' })}>
          <div className="name">Конвой (авто+лут)</div>
          <div className="meta">носій їде маршрутом · {lootTable}</div>
        </div>
        <div className="gm-brush" onClick={() => pick({ type: 'route' })}>
          <div className="name">Маршрут</div>
          <div className="meta">ENTER — точка, BACKSPACE — прибрати</div>
        </div>
        <div className="gm-brush" onClick={() => pick({ type: 'airdrop', model: 'prop_mil_crate_01' })}>
          <div className="name">Аірдроп</div>
          <div className="meta">ящик падає з неба · {lootTable}</div>
        </div>
        <div className="gm-brush" onClick={() => pick({ type: 'heli', model: 'frogger' })}>
          <div className="name">Гелікоптер</div>
          <div className="meta">прилітає, сідає, вікно 90с · {lootTable}</div>
        </div>
      </div>
    </div>
  )
}

// ── Інспектор вибраного обʼєкта ──────────────────────────────────────────────
function Inspector({ sel, combat, lootTables }) {
  const update = (patch) => !isBrowser && sendToLua('gm:editor:updateSelected', patch)
  const del = () => !isBrowser && sendToLua('gm:editor:deleteSelected')
  const dup = () => !isBrowser && sendToLua('gm:editor:dupSelected')

  const isPed = sel.type === 'ped'
  const isContainer = sel.type === 'container'
  const isConvoy = sel.type === 'convoy'
  const isHeli = sel.type === 'heli'
  const isAirdrop = sel.type === 'airdrop'
  const isZone = sel.type === 'zone'

  return (
    <div className="gm-inspector">
      <div className="gm-inspector-head">
        <span>Інспектор — {typeLabel(sel)}</span>
        <div style={{ display: 'flex', gap: 6 }}>
          <button className="gm-btn sm ghost" onClick={dup}>Дублювати</button>
          <button className="gm-btn sm danger" onClick={del}>Видалити</button>
        </div>
      </div>
      <div className="gm-inspector-body">
        {isPed && (
          <>
            <div className="gm-field">
              <label>Бойовий профіль</label>
              <select className="gm-select" value={sel.profile || 'soldier'}
                      onChange={(e) => update({ profile: e.target.value })}>
                {combat.map((c) => <option key={c.id} value={c.id}>{c.label}</option>)}
              </select>
            </div>
            <div className="gm-field">
              <label>К-сть у групі (на 4 гравців)</label>
              <input type="number" min={1} max={24} className="gm-input"
                     value={sel.count || 1}
                     onChange={(e) => update({ count: Math.max(1, Math.min(24, +e.target.value || 1)) })} />
            </div>
            <div className="gm-field">
              <label>Хвиля (0 = одразу, 1+ = приходить у хвилі N)</label>
              <input type="number" min={0} max={8} className="gm-input" value={sel.wave ?? 0}
                     onChange={(e) => update({ wave: Math.max(0, Math.min(8, +e.target.value || 0)) })} />
            </div>
            <label className="gm-check">
              <input type="checkbox" checked={sel.arrival === true}
                     onChange={(e) => update({ arrival: e.target.checked })} />
              Прибуває на авто (під'їжджає й висаджується)
            </label>
          </>
        )}
        {isContainer && (
          <>
            <div className="gm-field">
              <label>Лут-таблиця</label>
              <select className="gm-select" value={sel.lootTable || 'standard'}
                      onChange={(e) => update({ lootTable: e.target.value })}>
                {lootTables.map((t) => <option key={t.id} value={t.id}>{t.label}</option>)}
              </select>
            </div>
            <label className="gm-check">
              <input type="checkbox" checked={sel.objective !== false}
                     onChange={(e) => update({ objective: e.target.checked })} />
              Ціль місії (треба забрати, щоб завершити)
            </label>
            <div style={{ fontSize: 11, color: 'var(--muted)' }}>
              Носій: {sel.carrier === 'vehicle' ? 'транспорт (багажник)' : 'проп (ящик)'}
            </div>
          </>
        )}
        {isZone && (
          <>
            <div className="gm-field">
              <label>Призначення</label>
              <select className="gm-select" value={sel.purpose || 'hold'}
                      onChange={(e) => update({ purpose: e.target.value })}>
                <option value="hold">Утримання (зачистити й тримати)</option>
                <option value="reach">Досягнення (прибути на місце)</option>
              </select>
            </div>
            <div className="gm-field">
              <label>Радіус (м)</label>
              <input type="number" min={2} max={100} className="gm-input" value={sel.radius ?? 15}
                     onChange={(e) => update({ radius: Math.max(2, Math.min(100, +e.target.value || 15)) })} />
            </div>
            {sel.purpose !== 'reach' && (
              <div className="gm-field">
                <label>Час утримання (сек)</label>
                <input type="number" min={5} max={900} className="gm-input" value={sel.holdSeconds ?? 120}
                       onChange={(e) => update({ holdSeconds: Math.max(5, +e.target.value || 120) })} />
              </div>
            )}
          </>
        )}
        {isAirdrop && (
          <div className="gm-field">
            <label>Лут у ящику</label>
            <select className="gm-select" value={sel.lootTable || 'rich'}
                    onChange={(e) => update({ lootTable: e.target.value })}>
              {lootTables.map((t) => <option key={t.id} value={t.id}>{t.label}</option>)}
            </select>
          </div>
        )}
        {isHeli && (
          <>
            <div className="gm-field">
              <label>Лут (вантаж гелікоптера)</label>
              <select className="gm-select" value={sel.lootTable || 'rich'}
                      onChange={(e) => update({ lootTable: e.target.value })}>
                {lootTables.map((t) => <option key={t.id} value={t.id}>{t.label}</option>)}
              </select>
            </div>
            <div className="gm-field">
              <label>Профіль охорони</label>
              <select className="gm-select" value={sel.escortProfile || 'merc'}
                      onChange={(e) => update({ escortProfile: e.target.value })}>
                {combat.map((c) => <option key={c.id} value={c.id}>{c.label}</option>)}
              </select>
            </div>
            <div className="gm-field">
              <label>Охорони на майданчику</label>
              <input type="number" min={0} max={8} className="gm-input" value={sel.escortCount ?? 3}
                     onChange={(e) => update({ escortCount: Math.max(0, Math.min(8, +e.target.value || 0)) })} />
            </div>
            <div style={{ fontSize: 11, color: 'var(--muted)' }}>
              Прилітає, сідає; вантаж можна забрати лише після посадки. Вікно {'~'}90с, потім злітає.
            </div>
          </>
        )}
        {isConvoy && (
          <>
            <div className="gm-field">
              <label>Лут у носії</label>
              <select className="gm-select" value={sel.lootTable || 'standard'}
                      onChange={(e) => update({ lootTable: e.target.value })}>
                {lootTables.map((t) => <option key={t.id} value={t.id}>{t.label}</option>)}
              </select>
            </div>
            <div className="gm-field">
              <label>Профіль охорони</label>
              <select className="gm-select" value={sel.escortProfile || 'gang'}
                      onChange={(e) => update({ escortProfile: e.target.value })}>
                {combat.map((c) => <option key={c.id} value={c.id}>{c.label}</option>)}
              </select>
            </div>
            <div className="gm-field">
              <label>Охорони в носії (+ водій)</label>
              <input type="number" min={0} max={6} className="gm-input"
                     value={sel.escortCount ?? 3}
                     onChange={(e) => update({ escortCount: Math.max(0, Math.min(6, +e.target.value || 0)) })} />
            </div>
            <div style={{ fontSize: 11, color: 'var(--muted)' }}>
              Носій їде маршрутом; зупиниться, коли вб'ють водія. Не забудьте намалювати «Маршрут».
            </div>
          </>
        )}
      </div>
    </div>
  )
}

function typeLabel(sel) {
  if (sel.type === 'ped') return `ворог (${sel.profile || 'soldier'})`
  if (sel.type === 'container') return sel.carrier === 'vehicle' ? 'транспорт з лутом' : 'контейнер'
  if (sel.type === 'convoy') return 'конвой (носій)'
  if (sel.type === 'airdrop') return 'аірдроп (ящик)'
  if (sel.type === 'heli') return 'гелікоптер'
  if (sel.type === 'zone') return sel.purpose === 'reach' ? 'зона досягнення' : 'зона утримання'
  return sel.type
}

function defaultModel(profile) {
  const map = {
    thug: 'g_m_y_lost_01', guard: 's_m_m_security_01', soldier: 'g_m_y_salvaboss_01',
    pro: 'g_m_m_chemwork_01', sniper: 's_m_y_blackops_01', breacher: 'g_m_y_armgoon_01',
    boss: 'g_m_y_mexgoon_03',
  }
  return map[profile] || 'g_m_y_lost_01'
}
