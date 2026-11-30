"""Prepare the queued FX and ENC1 preset fixes for the confirmed AUM 15.34 iPad export."""
import hashlib
import plistlib
import sys
from pathlib import Path

args = sys.argv[1:]
duck_prep = bool(args and args[0] == "--duck-prep")
if duck_prep:
    args.pop(0)
source, destination = map(Path, args)
data = source.read_bytes()
if hashlib.sha256(data).hexdigest() != "466b482da0e7c94f087bc161c1ea304eed95115489f5251f3aad958501c23985":
    raise SystemExit("Expected the confirmed AUM 15.34 iPad export")
archive = plistlib.loads(data)
objects = archive["$objects"]
index = 658
original = objects[index]
script = original.decode("utf-8") if isinstance(original, bytes) else original
before = """    sceneActive = 0
    Call @CaptureRecallCurve
    recallRatio = 1
    Call @ApplyRecallCurve"""
after = """    sceneActive = 0
    // An in-flight QUEUE curve already owns these FX.
    if HostRunning = 1 and autoPch = pchActive
      autoOverride = -1
    else
      Call @CaptureRecallCurve
      recallRatio = 1
      Call @ApplyRecallCurve
    endif"""
if script.count(before) != 1:
    raise SystemExit("Unexpected LOCAL 1 activation path")
patched = script.replace(before, after)
def edit(script, old, new):
    if script.count(old) != 1:
        raise SystemExit(f"Unexpected script anchor: {old}")
    return script.replace(old, new)

# Keep the archived 15-cell preset layout. Filter values have their own arrays.
patched = edit(patched, "  scenePch = -1\n  diagPresetTicks", """  if Unassigned filterPresetSchema
    filterPresetSchema = 1
    FillArray filterScene, 64, 8
    FillArray filterLocal1, 64, 64
    FillArray filterLocal8, 64, 64
  endif
  filterRecallGesture = GLOBAL96
  filterMorphGesture = GLOBAL96
  scenePch = -1
  diagPresetTicks""")
patched = edit(patched, "  manualRecallTicks = -1\n  autoOverride = pchActive\n  yellowClock", """  manualRecallTicks = -1
  GLOBAL95 = -1
  autoOverride = pchActive
  yellowClock""")
patched = edit(patched, "\n@CaptureRecallCurve\n", """
@CaptureRecallCurve
  filterSlot = sceneActive
  filterProject = scenePch
  Call @FilterReference
  filterOrigin = GLOBAL94
  filterGoal = filterReference
  filterRecallGesture = GLOBAL96
""")
patched = edit(patched, "  autoRatio = recallRatio * recallRatio * (3 - 2 * recallRatio)", """  autoRatio = recallRatio * recallRatio * (3 - 2 * recallRatio)
  if filterGoal >= 0 and filterRecallGesture = GLOBAL96
    GLOBAL95 = Round (filterOrigin + (filterGoal - filterOrigin) * autoRatio)
  endif""")
patched = edit(patched, "  sceneExists[sceneActive] = 1\n  sceneOffset", """  sceneExists[sceneActive] = 1
  filterScene[sceneActive] = GLOBAL94
  sceneOffset""")
patched = edit(patched, "    localHas1[pchActive] = 1\n  else\n    localHas8[pchActive] = 1", """    localHas1[pchActive] = 1
    filterLocal1[pchActive] = GLOBAL94
  else
    localHas8[pchActive] = 1
    filterLocal8[pchActive] = GLOBAL94""")
patched = edit(patched, "  if sceneCompared = 0\n    sceneNear = 0", """  if sceneHasReference = 1
    filterSlot = sceneActive
    filterProject = scenePch
    Call @FilterReference
    if filterReference <> GLOBAL94
      sceneNear = 0
    endif
  endif
  if sceneCompared = 0
    sceneNear = 0""")
patched = edit(patched, "@MorphStart\n  if morphEnabled[morphNext] = 1 or morphEngaged = 1", """@MorphStart
  if morphEnabled[morphNext] = 1 or morphEngaged = 1
    filterMorphOrigin = GLOBAL94
    filterMorphGesture = GLOBAL96
    if morphEngaged = 0 or morphRebase = 1
      filterMorphHome = filterMorphOrigin
    endif
    if morphEnabled[morphNext] = 1
      filterSlot = morphSlots[morphNext]
      filterProject = pchActive
      Call @FilterReference
      filterMorphGoal = filterReference
      if filterMorphGoal < 0
        filterMorphGoal = filterMorphOrigin
      endif
    else
      filterMorphGoal = filterMorphHome
    endif""")
patched = edit(patched, "    morphRatio = (morphFader - morphStartCC) / (morphEndCC - morphStartCC)", """    morphRatio = (morphFader - morphStartCC) / (morphEndCC - morphStartCC)
    if filterMorphGesture = GLOBAL96
      // FADER1 takes the filter away from the automatic QUEUE curve.
      filterRecallGesture = -1
      GLOBAL95 = Round (filterMorphOrigin + (filterMorphGoal - filterMorphOrigin) * morphRatio)
    endif""")
patched += """
@FilterReference
  filterReference = -1
  if sceneExists[filterSlot] = 1
    filterReference = filterScene[filterSlot]
  endif
  if filterProject >= 0
    if filterSlot = 0 and localHas1[filterProject] = 1
      filterReference = filterLocal1[filterProject]
    elseif filterSlot = 7 and localHas8[filterProject] = 1
      filterReference = filterLocal8[filterProject]
    endif
  endif
@End
"""
if not duck_prep:
    # Keep the original DRY/WET fader messages. Send ducking to a separate strip.
    patched = edit(patched, "  lastWet = -1", """  lastWet = -1
  duckWord = 16383
  duckTimeout = 0""")
    patched = edit(patched, "\n@OnHostStop\n", """
@OnHostStop
  duckTimeout = 0
  Call @DuckUnity
""")
    patched = edit(patched, "  if MIDICommand = 224 and MIDIChannel = 0", """  if MIDICommand = 224 and MIDIChannel = 1
    if HostRunning = 1
      duckAmount = (MIDIByte2 + 128 * MIDIByte3) / 16383
      duckTarget = Round ((Sqrt (1 - duckAmount)) * 16383)
      if duckTarget <> duckWord
        SendMIDIPitchbend 10, duckTarget
        duckWord = duckTarget
      endif
      duckTimeout = 10
    endif
    Exit
  endif
  if MIDICommand = 224 and MIDIChannel = 0""")
    patched = edit(patched, "\n@OnTimer\n", """
@OnTimer
  if duckTimeout > 0
    duckTimeout = duckTimeout - 1
    if duckTimeout = 0
      Call @DuckUnity
    endif
  endif
""")
    patched += """
@DuckUnity
  if duckWord <> 16383
    SendMIDIPitchbend 10, 16383
    duckWord = 16383
  endif
@End
"""
objects[index] = patched.encode("utf-8") if isinstance(original, bytes) else patched
circuit_index = 888
circuit_original = objects[circuit_index]
circuit = circuit_original.decode("utf-8") if isinstance(circuit_original, bytes) else circuit_original
init, rest = circuit.split("\n@CircuitInitRecall\n", 1)
body, rest = rest.split("\n@End", 1)
send = "        Call @CircuitSend"
if body.count(send) != 1:
    raise SystemExit("Unexpected CIRCUIT INIT path")
body = body.replace(send, """        if packetChannel <> 15 or packetCC <> 74
          Call @CircuitSend
        endif""")
body += """
  packetChannel = 15
  packetCC = 74
  packetValue = 64
  Call @CircuitSend"""
circuit = init + "\n@CircuitInitRecall\n" + body + "\n@End" + rest
# M3 owns the actual value and a one-value command mailbox.
circuit = edit(circuit, "\n  filterValue = 64\n", """
  filterValue = 64
  GLOBAL94 = filterValue
  GLOBAL95 = -1
  GLOBAL96 = 0
""")
circuit = edit(circuit, "    if filterDelta <> 0\n", """    if filterDelta <> 0
      Call @FilterManual
""")
circuit = edit(circuit, "    filterValue = 64\n    packetChannel = 15", """    Call @FilterManual
    filterValue = 64
    packetChannel = 15""")
circuit = edit(circuit, "@OnTimer\n", """@OnTimer
  if GLOBAL95 >= 0
    packetValue = GLOBAL95
    GLOBAL95 = -1
    if packetValue <> filterValue
      packetChannel = 15
      packetCC = 74
      Call @CircuitSend
    endif
  endif
""")
circuit = edit(circuit, "    filterValue = packetValue\n", """    filterValue = packetValue
    GLOBAL94 = filterValue
""")
circuit = edit(circuit, "@OnHostStop\n", """@OnHostStop
  GLOBAL95 = -1
""")
circuit = edit(circuit, "  packetValue = 64\n  Call @CircuitSend\n@End", """  Call @FilterManual
  packetValue = 64
  Call @CircuitSend
@End""")
circuit += """
@FilterManual
  GLOBAL95 = -1
  GLOBAL96 = GLOBAL96 + 1
@End
"""
objects[circuit_index] = circuit.encode("utf-8") if isinstance(circuit_original, bytes) else circuit
if not duck_prep:
    # Bus C was unused in the confirmed export. Keep BUS FINAL and the kick on A.
    uid = plistlib.UID

    def append(value):
        objects.append(value)
        return uid(len(objects) - 1)

    def with_key(record, key, value):
        position = next(i for i, entry in enumerate(record["NS.keys"]) if objects[entry.data] == key)
        entries = list(record["NS.objects"])
        entries[position] = value
        return dict(record, **{"NS.objects": entries})

    duck_bus = 2
    duck_index = 5
    unity = uid(2191)
    duck_name = append("SIDECHAIN")
    assert objects[unity.data] == .7071067690849304
    assert objects[1045]["busIndex"] == objects[1105]["busIndex"] == objects[1036]["busIndex"] == 0
    assert objects[1102]["busIndex"] == 1
    assert not any(isinstance(obj, dict) and obj.get("busIndex") == duck_bus for obj in objects)
    objects[1840] = with_key(objects[1840], "customName", duck_name)
    for node in (1045, 1105):
        objects[node] = dict(objects[node], busIndex=duck_bus)
    duck_source = append(dict(objects[1249], busIndex=duck_bus))
    duck_destination = append(dict(objects[1036]))
    duck_strip = append(dict(objects[52], index=duck_index, title=duck_name, nodeCount=2,
                             faderLevel=objects[unity.data], navCollapsed=False))
    duck_nodes = append(dict(objects[1248], **{"NS.objects": [duck_source, duck_destination]}))
    for collection, item in ((41, duck_strip), (55, duck_nodes)):
        objects[collection] = dict(objects[collection], **{"NS.objects": objects[collection]["NS.objects"] + [item]})

    # Use the same AUM volume mapping and unity endpoint as the existing DRY/WET.
    volume_map = with_key(objects[2188], "channel", append(10))
    duck_controls = append({
        "NS.keys": [uid(2039), uid(2175)],
        "NS.objects": [uid(2187), append(volume_map)],
        "$class": uid(188),
    })
    duck_midi_channel = append({
        "NS.keys": [uid(2039), uid(2111)],
        "NS.objects": [uid(2192), duck_controls],
        "$class": uid(188),
    })
    objects[2098] = dict(objects[2098], **{
        "NS.keys": objects[2098]["NS.keys"] + [append("chan5")],
        "NS.objects": objects[2098]["NS.objects"] + [duck_midi_channel],
    })

output = plistlib.dumps(archive, fmt=plistlib.FMT_BINARY, sort_keys=False)
verified = plistlib.loads(output)
baseline = plistlib.loads(data)
before = baseline["$objects"]
after = verified["$objects"]
changed = {i for i, (old, new) in enumerate(zip(before, after)) if old != new}
allowed = {index, circuit_index}
if not duck_prep:
    allowed.update({41, 55, 1045, 1105, 1840, 2098})
if changed != allowed or verified["$top"] != baseline["$top"] or verified != archive:
    raise SystemExit(f"Unexpected archive changes: {changed ^ allowed}")
with destination.open("xb") as target:
    target.write(output)
