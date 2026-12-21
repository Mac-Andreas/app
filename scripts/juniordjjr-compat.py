import sys

CHANGES = {
    'pedfuncs': [
        ('PedFuncs/PedFuncs.cpp', '&& info->originalRemap[i] > 0)', '&& info->originalRemap[i] != nullptr)'),
        ('PedFuncs/PedFuncs.cpp', 'if (info->originalRemap[i] > 0)', 'if (info->originalRemap[i] != nullptr)'),
    ],
    'wheeldetach': [
        ('WheelDetach/WheelDetach.cpp', 'm_pHandlingData->m_nModelFlags.m_bDoubleRwheels', 'm_pHandlingData->m_bDoubleRwheels', 2),
    ],
    'mixsets': [
        ('MixSets/MixSets.cpp', 'if (veh->m_apPassengers[i] > 0)', 'if (veh->m_apPassengers[i] != nullptr)'),
        ('MixSets/MixSets.cpp', 'm_pHandlingData->m_nModelFlags.m_bDoubleRwheels',
         'm_pHandlingData->m_bDoubleRwheels'),
        ('MixSets/MixSets.cpp',
         'void __declspec(naked) PedWeaponDrawDist_ASM()\n{\n'
         '\tMixSets::G_PedWeaponDrawDist_Final = MixSets::G_PedWeaponDrawDist * TheCamera.m_fLODDistMultiplier;\n'
         '\t__asm {\n',
         'static void __cdecl PedWeaponDrawDist_Calc()\n{\n'
         '\tMixSets::G_PedWeaponDrawDist_Final = MixSets::G_PedWeaponDrawDist * TheCamera.m_fLODDistMultiplier;\n}\n'
         'void __declspec(naked) PedWeaponDrawDist_ASM()\n{\n'
         '\t__asm {\n\t\tpushad\n\t\tcall    PedWeaponDrawDist_Calc\n\t\tpopad\n'),
        ('MixSets/MixSets.cpp', 'cmp[esi + 0x328], 0', 'cmp dword ptr [esi + 0x328], 0'),
        ('MixSets/IMFX/Gunflashes.cpp',
         'MyTriggerGunflash(&g_fx, 0, driver, CVector(0.0f, 0.0f, 0.0f), CVector(0.0f, 0.0f, 0.0f), true);',
         'CVector origin(0.0f, 0.0f, 0.0f), target(0.0f, 0.0f, 0.0f);\n'
         '    MyTriggerGunflash(&g_fx, 0, driver, origin, target, true);'),
    ],
    'vehfuncs': [
        ('VehFuncs/VehFuncs.cpp', 'm_pHandlingData->m_nModelFlags.m_bDoubleExhaust',
         'm_pHandlingData->m_bDoubleExhaust'),
        ('VehFuncs/VehFuncs.cpp', 'm_pHandlingData->m_nHandlingFlags.m_bSwingingChassis',
         'm_pHandlingData->m_bSwingingChassis'),
        ('VehFuncs/Characteristics.cpp', 'm_pHandlingData->m_nModelFlags.m_bDoubleExhaust',
         'm_pHandlingData->m_bDoubleExhaust'),
        ('VehFuncs/Characteristics.cpp', 'm_pHandlingData->m_nHandlingFlags.m_bSwingingChassis',
         'm_pHandlingData->m_bSwingingChassis'),
        ('VehFuncs/injectorAddons/injectorAddons.hpp', 'add[esp + 12], 4', 'add dword ptr [esp + 12], 4'),
        ('VehFuncs/injectorAddons/injectorAddons.hpp', 'sub[esp + 12 + 4], 4', 'sub dword ptr [esp + 12 + 4], 4'),
        ('VehFuncs/DamageableRearWings.cpp', 'movzx   eax, [esp + 0x78]', 'movzx   eax, word ptr [esp + 0x78]', 2),
        ('VehFuncs/DamageableRearWings.cpp', 'fld[esp + 0x74]', 'fld dword ptr [esp + 0x74]'),
        ('VehFuncs/DamageableRearWings.cpp', 'fstp[esp]  // intensity', 'fstp dword ptr [esp]  // intensity'),
        ('VehFuncs/VehFuncs.cpp', 'ApplyGSX();', '/* ApplyGSX(): no gsx.asi on the Mac */'),
    ],
}

pack, root = sys.argv[1], sys.argv[2]
for rel, old, new, *times in CHANGES.get(pack, []):
    times = times[0] if times else 1
    path = f'{root}/{rel}'
    text = open(path, encoding='latin-1', newline='').read()
    crlf = '\r\n' in text
    o, n = (old.replace('\n', '\r\n'), new.replace('\n', '\r\n')) if crlf else (old, new)
    if text.count(o) != times:
        sys.exit(f'juniordjjr-compat: {rel}: expected {times} of {old[:60]!r}, found {text.count(o)}')
    open(path, 'w', encoding='latin-1', newline='').write(text.replace(o, n))
