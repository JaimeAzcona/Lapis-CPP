{
    This file is part of Dev-C++
    Copyright (c) 2004 Bloodshed Software

    Dev-C++ is free software; you can redistribute it and/or modify
    it under the terms of the GNU General Public License as published by
    the Free Software Foundation; either version 2 of the License, or
    (at your option) any later version.

    Dev-C++ is distributed in the hope that it will be useful,
    but WITHOUT ANY WARRANTY; without even the implied warranty of
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
    GNU General Public License for more details.

    You should have received a copy of the GNU General Public License
    along with Dev-C++; if not, write to the Free Software
    Foundation, Inc., 59 Temple Place, Suite 330, Boston, MA  02111-1307  USA
}

// Both compilers use the same option order. Project files persist these indices.
procedure TdevCompilerSet.SetOptions;
var
  sl, sl2: TStringList;
  CPUNumber: Integer;
begin

  // C options
  AddOption(ID_COPT_ANSIC, ID_COPT_GRP_C, True, True, False, 0, '-ansi', nil);
  AddOption(ID_COPT_NOASM, ID_COPT_GRP_C, True, True, False, 0, '-fno-asm', nil);
  AddOption(ID_COPT_TRADITIONAL, ID_COPT_GRP_C, True, True, False, 0, '-traditional-cpp', nil);

  // Optimization
  sl := TStringList.Create;
  sl.Add(''); // /!\ Must contain a starting empty value in order to do not have always to pass the parameter
  sl.Add('This CPU=native');
  sl.Add('x86-64: A generic CPU with 64-bit extensions=x86-64');
  sl.Add('i386: Original Intel i386 CPU=i386');
  sl.Add('i486: Intel i486 CPU. (No scheduling is implemented for this chip.)=i486');
  sl.Add('i586: Intel Pentium CPU with no MMX support.=i586');
  sl.Add('pentium: Intel Pentium CPU with no MMX support.=pentium');
  sl.Add('lakemont: Intel Lakemont MCU, based on Intel Pentium CPU.=lakemont');
  sl.Add('pentium-mmx: Intel Pentium MMX CPU, based on Pentium core with MMX instruction set support.=pentium-mmx');
  sl.Add('pentiumpro: Intel Pentium Pro CPU.=pentiumpro');
  sl.Add('i686: When used with -march, the Pentium Pro instruction set is used, so the code runs on all i686 family chips. When used with -mtune, it has the same meaning as ''generic''.=i686');
  sl.Add('pentium2: Intel Pentium II CPU, based on Pentium Pro core with MMX instruction set support.=pentium2');
  sl.Add('pentium3: Intel Pentium III CPU, based on Pentium Pro core with MMX and SSE instruction set support.=pentium3');
  sl.Add('pentium3m: Intel Pentium III CPU, based on Pentium Pro core with MMX and SSE instruction set support.=pentium3m');
  sl.Add('pentium-m: Intel Pentium M; low-power version of Intel Pentium III CPU with MMX, SSE and SSE2 instruction set support. Used by Centrino notebooks.=pentium-m');
  sl.Add('pentium4: Intel Pentium 4 CPU with MMX, SSE and SSE2 instruction set support.=pentium4');
  sl.Add('pentium4m: Intel Pentium 4 CPU with MMX, SSE and SSE2 instruction set support.=pentium4m');
  sl.Add('prescott: Improved version of Intel Pentium 4 CPU with MMX, SSE, SSE2 and SSE3 instruction set support.=prescott');
  sl.Add('nocona: Improved version of Intel Pentium 4 CPU with 64-bit extensions, MMX, SSE, SSE2 and SSE3 instruction set support.=nocona');
  sl.Add('core2: Intel Core 2 CPU with 64-bit extensions, MMX, SSE, SSE2, SSE3 and SSSE3 instruction set support.=core2');
  sl.Add('nehalem: Intel Nehalem CPU with 64-bit extensions, MMX, SSE, SSE2, SSE3, SSSE3, SSE4.1, SSE4.2 and POPCNT instruction set support.=nehalem');
  sl.Add('westmere: Intel Westmere CPU with 64-bit extensions, MMX, SSE, SSE2, SSE3, SSSE3, SSE4.1, SSE4.2, POPCNT, AES and PCLMUL instruction set support.=westmere');
  sl.Add('sandybridge: Intel Sandy Bridge CPU with 64-bit extensions, MMX, SSE, SSE2, SSE3, SSSE3, SSE4.1, SSE4.2, POPCNT, AVX, AES and PCLMUL instruction set support.=sandybridge');
  sl.Add('ivybridge: Intel Ivy Bridge CPU with 64-bit extensions, MMX, SSE, SSE2, SSE3, SSSE3, SSE4.1, SSE4.2, POPCNT, AVX, AES, PCLMUL, FSGSBASE, RDRND and F16C instruction set support.=ivybridge');
  sl.Add('haswell: Intel Haswell CPU with 64-bit extensions, MOVBE, MMX, SSE, SSE2, SSE3, SSSE3, SSE4.1, SSE4.2, POPCNT, AVX, AVX2, AES, PCLMUL, FSGSBASE, RDRND, FMA, BMI, BMI2 and F16C instruction set support.=haswell');
  sl.Add('broadwell: Intel Broadwell CPU with 64-bit extensions, MOVBE, MMX, SSE, SSE2, SSE3, SSSE3, SSE4.1, SSE4.2, POPCNT, AVX, AVX2, AES, PCLMUL, FSGSBASE, RDRND, FMA, BMI, BMI2, F16C, RDSEED, ADCX and PREFETCHW instruction set support.=broadwell');
  sl.Add('skylake: Intel Skylake CPU with 64-bit extensions, MOVBE, MMX, SSE, SSE2, SSE3, SSSE3, SSE4.1, SSE4.2, POPCNT, AVX, AVX2, AES, PCLMUL, FSGSBASE, RDRND, FMA, BMI, BMI2, F16C, RDSEED, ADCX, PREFETCHW, CLFLUSHOPT, XSAVEC and ' + 'XSAVES instruction set support.=skylake');
  sl.Add('bonnell: Intel Bonnell CPU with 64-bit extensions, MOVBE, MMX, SSE, SSE2, SSE3 and SSSE3 instruction set support.=bonnell');
  sl.Add('silvermont: Intel Silvermont CPU with 64-bit extensions, MOVBE, MMX, SSE, SSE2, SSE3, SSSE3, SSE4.1, SSE4.2, POPCNT, AES, PCLMUL and RDRND instruction set support.=silvermont');
  sl.Add('goldmont: Intel Goldmont CPU with 64-bit extensions, MOVBE, MMX, SSE, SSE2, SSE3, SSSE3, SSE4.1, SSE4.2, POPCNT, AES, PCLMUL, RDRND, XSAVE, XSAVEOPT and FSGSBASE instruction set support.=goldmont');
  sl.Add('goldmont-plus: Intel Goldmont Plus CPU with 64-bit extensions, MOVBE, MMX, SSE, SSE2, SSE3, SSSE3, SSE4.1, SSE4.2, POPCNT, AES, PCLMUL, RDRND, XSAVE, XSAVEOPT, FSGSBASE, PTWRITE, RDPID, SGX and UMIP instruction set support.=goldmont-plus');
  sl.Add('tremont: Intel Tremont CPU with 64-bit extensions, MOVBE, MMX, SSE, SSE2, SSE3, SSSE3, SSE4.1, SSE4.2, POPCNT, AES, PCLMUL, RDRND, XSAVE, XSAVEOPT, FSGSBASE, PTWRITE, RDPID, SGX, UMIP, GFNI-SSE, CLWB and ENCLV instruction set support.=tremont');
  sl.Add('knl: Intel Knight''s Landing CPU with 64-bit extensions, MOVBE, MMX, SSE, SSE2, SSE3, SSSE3, SSE4.1, SSE4.2, POPCNT, AVX, AVX2, AES, PCLMUL, FSGSBASE, RDRND, FMA, BMI, BMI2, F16C, RDSEED, ADCX, PREFETCHW, AVX512F, AVX512PF, ' + 'AVX512ER and AVX512CD instruction set support.=knl');
  sl.Add('knm: Intel Knights Mill CPU with 64-bit extensions, MOVBE, MMX, SSE, SSE2, SSE3, SSSE3, SSE4.1, SSE4.2, POPCNT, AVX, AVX2, AES, PCLMUL, FSGSBASE, RDRND, FMA, BMI, BMI2, F16C, RDSEED, ADCX, PREFETCHW, AVX512F, AVX512PF, AVX512ER, ' + 'AVX512CD, AVX5124VNNIW, AVX5124FMAPS and AVX512VPOPCNTDQ instruction set support.=knm');
  sl.Add('avx512: Intel Skylake Server CPU with 64-bit extensions, MOVBE, MMX, SSE, SSE2, SSE3, SSSE3, SSE4.1, SSE4.2, POPCNT, PKU, AVX, AVX2, AES, PCLMUL, FSGSBASE, RDRND, FMA, BMI, BMI2, F16C, RDSEED, ADCX, PREFETCHW, CLFLUSHOPT, XSAVEC, XSAVES, ' + 'AVX512F, CLWB, AVX512VL, AVX512BW, AVX512DQ and AVX512CD instruction set support.=skylake-avx512');
  sl.Add('cannonlake: Intel Cannonlake Server CPU with 64-bit extensions, MOVBE, MMX, SSE, SSE2, SSE3, SSSE3, SSE4.1, SSE4.2, POPCNT, PKU, AVX, AVX2, AES, PCLMUL, FSGSBASE, RDRND, FMA, BMI, BMI2, F16C, RDSEED, ADCX, PREFETCHW, CLFLUSHOPT, XSAVEC, XSAVES, ' + 'AVX512F, AVX512VL, AVX512BW, AVX512DQ, AVX512CD, AVX512VBMI, AVX512IFMA, SHA and UMIP instruction set support.=cannonlake');
  sl.Add('icelake-client: Intel Icelake Client CPU with 64-bit extensions, MOVBE, MMX, SSE, SSE2, SSE3, SSSE3, SSE4.1, SSE4.2, POPCNT, PKU, AVX, AVX2, AES, PCLMUL, FSGSBASE, RDRND, FMA, BMI, BMI2, F16C, RDSEED, ADCX, PREFETCHW, CLFLUSHOPT, XSAVEC, XSAVES, ' + 'AVX512F, AVX512VL, AVX512BW, AVX512DQ, AVX512CD, AVX512VBMI, AVX512IFMA, SHA, CLWB, UMIP, RDPID, GFNI, AVX512VBMI2, AVX512VPOPCNTDQ, AVX512BITALG, AVX512VNNI, VPCLMULQDQ, VAES instruction set support.=icelake-client');
  sl.Add('icelake-server: Intel Icelake Server CPU with 64-bit extensions, MOVBE, MMX, SSE, SSE2, SSE3, SSSE3, SSE4.1, SSE4.2, POPCNT, PKU, AVX, AVX2, AES, PCLMUL, FSGSBASE, RDRND, FMA, BMI, BMI2, F16C, RDSEED, ADCX, PREFETCHW, CLFLUSHOPT, XSAVEC, XSAVES, ' + 'AVX512F, AVX512VL, AVX512BW, AVX512DQ, AVX512CD, AVX512VBMI, AVX512IFMA, SHA, CLWB, UMIP, RDPID, GFNI, AVX512VBMI2, AVX512VPOPCNTDQ, AVX512BITALG, AVX512VNNI, VPCLMULQDQ, VAES, PCONFIG and WBNOINVD instruction set support.=icelake-server');
  sl.Add('cascadelake: Intel Cascadelake CPU with 64-bit extensions, MOVBE, MMX, SSE, SSE2, SSE3, SSSE3, SSE4.1, SSE4.2, POPCNT, PKU, AVX, AVX2, AES, PCLMUL, FSGSBASE, RDRND, FMA, BMI, BMI2, F16C, RDSEED, ADCX, PREFETCHW, CLFLUSHOPT, XSAVEC, XSAVES, ' + 'AVX512F, CLWB, AVX512VL, AVX512BW, AVX512DQ, AVX512CD and AVX512VNNI instruction set support.=cascadelake');
  sl.Add('cooperlake: Intel cooperlake CPU with 64-bit extensions, MOVBE, MMX, SSE, SSE2, SSE3, SSSE3, SSE4.1, SSE4.2, POPCNT, PKU, AVX, AVX2, AES, PCLMUL, FSGSBASE, RDRND, FMA, BMI, BMI2, F16C, RDSEED, ADCX, PREFETCHW, CLFLUSHOPT, XSAVEC, XSAVES, ' + 'AVX512F, CLWB, AVX512VL, AVX512BW, AVX512DQ, AVX512CD, AVX512VNNI and AVX512BF16 instruction set support.=cooperlake');
  sl.Add('tigerlake: Intel Tigerlake CPU with 64-bit extensions, MOVBE, MMX, SSE, SSE2, SSE3, SSSE3, SSE4.1, SSE4.2, POPCNT, PKU, AVX, AVX2, AES, PCLMUL, FSGSBASE, RDRND, FMA, BMI, BMI2, F16C, RDSEED, ADCX, PREFETCHW, CLFLUSHOPT, XSAVEC, XSAVES, ' + 'AVX512F, AVX512VL, AVX512BW, AVX512DQ, AVX512CD, AVX512VBMI, AVX512IFMA, SHA, CLWB, UMIP, RDPID, GFNI, AVX512VBMI2, AVX512VPOPCNTDQ, AVX512BITALG, AVX512VNNI, ' + 'VPCLMULQDQ, VAES, PCONFIG, WBNOINVD, MOVDIRI, MOVDIR64B and AVX512VP2INTERSECT instruction set support.=tigerlake');
  sl.Add('sapphirerapids: Intel sapphirerapids CPU with 64-bit extensions, MOVBE, MMX, SSE, SSE2, SSE3, SSSE3, SSE4.1, SSE4.2, POPCNT, PKU, AVX, AVX2, AES, PCLMUL, FSGSBASE, RDRND, FMA, BMI, BMI2, F16C, RDSEED, ADCX, PREFETCHW, CLFLUSHOPT, XSAVEC, ' + 'XSAVES, AVX512F, CLWB, AVX512VL, AVX512BW, AVX512DQ, AVX512CD, AVX512VNNI, AVX512BF16, MOVDIRI, MOVDIR64B, AVX512VP2INTERSECT, ENQCMD, CLDEMOTE, PTWRITE, WAITPKG, SERIALIZE and TSXLDTRK instruction set support.=sapphirerapids');
  sl.Add('alderlake: Intel Alderlake CPU with 64-bit extensions, MOVBE, MMX, SSE, SSE2, SSE3, SSSE3, SSE4.1, SSE4.2, POPCNT, AVX, AVX2, AES, PCLMUL, FSGSBASE, RDRND, FMA, CLDEMOTE, PTWRITE, WAITPKG and SERIALIZE instruction set support.=alderlake');
  sl.Add('k6: AMD K6 CPU with MMX instruction set support.=k6');
  sl.Add('k6-2: Improved versions of AMD K6 CPU with MMX and 3DNow! instruction set support.=k6-2');
  sl.Add('k6-3: Improved versions of AMD K6 CPU with MMX and 3DNow! instruction set support.=k6-3');
  sl.Add('athlon: AMD Athlon CPU with MMX, 3dNOW!, enhanced 3DNow! and SSE prefetch instructions support.=athlon');
  sl.Add('athlon-tbird: AMD Athlon CPU with MMX, 3dNOW!, enhanced 3DNow! and SSE prefetch instructions support.=athlon-tbird');
  sl.Add('athlon-4: Improved AMD Athlon CPU with MMX, 3DNow!, enhanced 3DNow! and full SSE instruction set support.=athlon-4');
  sl.Add('athlon-xp: Improved AMD Athlon CPU with MMX, 3DNow!, enhanced 3DNow! and full SSE instruction set support.=athlon-xp');
  sl.Add('athlon-mp: Improved AMD Athlon CPU with MMX, 3DNow!, enhanced 3DNow! and full SSE instruction set support.=athlon-mp');
  sl.Add('k8: Processors based on the AMD K8 core with x86-64 instruction set support, including the AMD Opteron, Athlon 64, and Athlon 64 FX processors. (This supersets MMX, SSE, SSE2, 3DNow!, enhanced 3DNow! and 64-bit instruction set extensions.)=k8');
  sl.Add('opteron: Processors based on the AMD K8 core with x86-64 instruction set support, including the AMD Opteron, Athlon 64, and Athlon 64 FX processors. (This supersets MMX, SSE, SSE2, 3DNow!, enhanced 3DNow! and ' + '64-bit instruction set extensions.)=opteron');
  sl.Add('athlon64: Processors based on the AMD K8 core with x86-64 instruction set support, including the AMD Opteron, Athlon 64, and Athlon 64 FX processors. (This supersets MMX, SSE, SSE2, 3DNow!, enhanced 3DNow! and ' + '64-bit instruction set extensions.)=athlon64');
  sl.Add('athlon-fx: Processors based on the AMD K8 core with x86-64 instruction set support, including the AMD Opteron, Athlon 64, and Athlon 64 FX processors. (This supersets MMX, SSE, SSE2, 3DNow!, enhanced 3DNow! and ' + '64-bit instruction set extensions.)=athlon-fx');
  sl.Add('k8-sse3: Improved versions of AMD K8 cores with SSE3 instruction set support.=k8-sse3');
  sl.Add('opteron-sse3: Improved versions of AMD K8 cores with SSE3 instruction set support.=opteron-sse3');
  sl.Add('athlon64-sse3: Improved versions of AMD K8 cores with SSE3 instruction set support.=athlon64-sse3');
  sl.Add('amdfam10: CPUs based on AMD Family 10h cores with x86-64 instruction set support. (This supersets MMX, SSE, SSE2, SSE3, SSE4A, 3DNow!, enhanced 3DNow!, ABM and 64-bit instruction set extensions.)=amdfam10');
  sl.Add('barcelona: CPUs based on AMD Family 10h cores with x86-64 instruction set support. (This supersets MMX, SSE, SSE2, SSE3, SSE4A, 3DNow!, enhanced 3DNow!, ABM and 64-bit instruction set extensions.)=barcelona');
  sl.Add('bdver1: CPUs based on AMD Family 15h cores with x86-64 instruction set support. (This supersets FMA4, AVX, XOP, LWP, AES, PCLMUL, CX16, MMX, SSE, SSE2, SSE3, SSE4A, SSSE3, SSE4.1, SSE4.2, ABM and 64-bit instruction set extensions.)=bdver1');
  sl.Add('bdver2: AMD Family 15h core based CPUs with x86-64 instruction set support. (This supersets BMI, TBM, F16C, FMA, FMA4, AVX, XOP, LWP, AES, PCLMUL, CX16, MMX, SSE, SSE2, SSE3, SSE4A, SSSE3, SSE4.1, SSE4.2, ABM and ' + '64-bit instruction set extensions.)=bdver2');
  sl.Add('bdver3: AMD Family 15h core based CPUs with x86-64 instruction set support. (This supersets BMI, TBM, F16C, FMA, FMA4, FSGSBASE, AVX, XOP, LWP, AES, PCLMUL, CX16, MMX, SSE, SSE2, SSE3, SSE4A, SSSE3, SSE4.1, ' + 'SSE4.2, ABM and 64-bit instruction set extensions.)=bdver3');
  sl.Add('bdver4: AMD Family 15h core based CPUs with x86-64 instruction set support. (This supersets BMI, BMI2, TBM, F16C, FMA, FMA4, FSGSBASE, AVX, AVX2, XOP, LWP, AES, PCLMUL, CX16, MOVBE, MMX, SSE, SSE2, SSE3, SSE4A, ' + 'SSSE3, SSE4.1, SSE4.2, ABM and 64-bit instruction set extensions.)=bdver4');
  sl.Add('znver1: AMD Family 17h core based CPUs with x86-64 instruction set support. (This supersets BMI, BMI2, F16C, FMA, FSGSBASE, AVX, AVX2, ADCX, RDSEED, MWAITX, SHA, CLZERO, AES, PCLMUL, CX16, MOVBE, MMX, SSE, SSE2, ' + 'SSE3, SSE4A, SSSE3, SSE4.1, SSE4.2, ABM, XSAVEC, XSAVES, CLFLUSHOPT, POPCNT, and 64-bit instruction set extensions.)=znver1');
  sl.Add('znver2: AMD Family 17h core based CPUs with x86-64 instruction set support. (This supersets BMI, BMI2, CLWB, F16C, FMA, FSGSBASE, AVX, AVX2, ADCX, RDSEED, MWAITX, SHA, CLZERO, AES, PCLMUL, CX16, MOVBE, MMX, SSE, SSE2, ' + 'SSE3, SSE4A, SSSE3, SSE4.1, SSE4.2, ABM, XSAVEC, XSAVES, CLFLUSHOPT, POPCNT, RDPID, WBNOINVD, and 64-bit instruction set extensions.)=znver2');
  sl.Add('btver1: CPUs based on AMD Family 14h cores with x86-64 instruction set support. (This supersets MMX, SSE, SSE2, SSE3, SSSE3, SSE4A, CX16, ABM and 64-bit instruction set extensions.)=btver1');
  sl.Add('btver2: CPUs based on AMD Family 16h cores with x86-64 instruction set support. This includes MOVBE, F16C, BMI, AVX, PCLMUL, AES, SSE4.2, SSE4.1, CX16, ABM, SSE4A, SSSE3, SSE3, SSE2, SSE, MMX and 64-bit instruction set extensions.=btver2');
  sl.Add('winchip-c6: IDT WinChip C6 CPU, dealt in same way as i486 with additional MMX instruction set support.=winchip-c6');
  sl.Add('winchip2: IDT WinChip 2 CPU, dealt in same way as i486 with additional MMX and 3DNow! instruction set support.=winchip2');
  sl.Add('c3: VIA C3 CPU with MMX and 3DNow! instruction set support. (No scheduling is implemented for this chip.)=c3');
  sl.Add('c3-2: VIA C3-2 (Nehemiah/C5XL) CPU with MMX and SSE instruction set support. (No scheduling is implemented for this chip.)=c3-2');
  sl.Add('c7: VIA C7 (Esther) CPU with MMX, SSE, SSE2 and SSE3 instruction set support. (No scheduling is implemented for this chip.)=c7');
  sl.Add('samuel-2: VIA Eden Samuel 2 CPU with MMX and 3DNow! instruction set support. (No scheduling is implemented for this chip.)=samuel-2');
  sl.Add('nehemiah: VIA Eden Nehemiah CPU with MMX and SSE instruction set support. (No scheduling is implemented for this chip.)=nehemiah');
  sl.Add('esther: VIA Eden Esther CPU with MMX, SSE, SSE2 and SSE3 instruction set support. (No scheduling is implemented for this chip.)=esther');
  sl.Add('eden-x2: VIA Eden X2 CPU with x86-64, MMX, SSE, SSE2 and SSE3 instruction set support. (No scheduling is implemented for this chip.)=eden-x2');
  sl.Add('eden-x4: VIA Eden X4 CPU with x86-64, MMX, SSE, SSE2, SSE3, SSSE3, SSE4.1, SSE4.2, AVX and AVX2 instruction set support. (No scheduling is implemented for this chip.)=eden-x4');
  sl.Add('nano: Generic VIA Nano CPU with x86-64, MMX, SSE, SSE2, SSE3 and SSSE3 instruction set support. (No scheduling is implemented for this chip.)=nano');
  sl.Add('nano-1000: VIA Nano 1xxx CPU with x86-64, MMX, SSE, SSE2, SSE3 and SSSE3 instruction set support. (No scheduling is implemented for this chip.)=nano-1000');
  sl.Add('nano-2000: VIA Nano 2xxx CPU with x86-64, MMX, SSE, SSE2, SSE3 and SSSE3 instruction set support. (No scheduling is implemented for this chip.)=nano-2000');
  sl.Add('nano-3000: VIA Nano 3xxx CPU with x86-64, MMX, SSE, SSE2, SSE3, SSSE3 and SSE4.1 instruction set support. (No scheduling is implemented for this chip.)=nano-3000');
  sl.Add('nano-x2: VIA Nano Dual Core CPU with x86-64, MMX, SSE, SSE2, SSE3, SSSE3 and SSE4.1 instruction set support. (No scheduling is implemented for this chip.)=nano-x2');
  sl.Add('nano-x4: VIA Nano Quad Core CPU with x86-64, MMX, SSE, SSE2, SSE3, SSSE3 and SSE4.1 instruction set support. (No scheduling is implemented for this chip.)=nano-x4');
  sl.Add('geode: AMD Geode embedded processor with MMX and 3DNow! instruction set support.=geode');

  AddOption(ID_COPT_ARCH, ID_COPT_GRP_CODEGEN, True, True, False, 0, '-march=', sl);

  // Optimization
  sl2 := TStringList.Create;
  sl2.Assign(sl);
  sl2.Insert(2, 'generic: Produce code optimized for the most common IA32/AMD64/EM64T processors=generic');
  sl2.Insert(3, 'intel: Produce code optimized for the most current Intel processors, which are Haswell and Silvermont for this version of GCC=intel');

  AddOption(ID_COPT_TUNE, ID_COPT_GRP_CODEGEN, True, True, False, 0, '-mtune=', sl2);

  // Built-in processor functions
  sl := TStringList.Create;
  sl.Add(''); // /!\ Must contain a starting empty value in order to do not have always to pass the parameter
  sl.Add('cmov: CMOV instruction.=cmov');
  sl.Add('mmx: MMX instructions.=mmx');
  sl.Add('m3dnow: 3DNow=3dnow');
  sl.Add('m3dnowa: 3DNow=3dnowa');
  sl.Add('popcnt: POPCNT instruction.=popcnt');
  sl.Add('sse: SSE instructions.=sse');
  sl.Add('sse2: SSE2 instructions.=sse2');
  sl.Add('sse3: SSE3 instructions.=sse3');
  sl.Add('ssse3: SSSE3 instructions.=ssse3');
  sl.Add('sse4.1: SSE4.1 instructions.=sse4.1');
  sl.Add('sse4.2: SSE4.2 instructions.=sse4.2');
  sl.Add('avx: AVX instructions.=avx');
  sl.Add('avx2: AVX2 instructions.=avx2');
  sl.Add('sse4a: SSE4A instructions.=sse4a');
  sl.Add('fma4: FMA4 instructions.=fma4');
  sl.Add('xop: XOP instructions.=xop');
  sl.Add('fma: FMA instructions.=fma');
  sl.Add('avx512f: AVX512F instructions.=avx512f');
  sl.Add('bmi: BMI instructions.=bmi');
  sl.Add('bmi2: BMI2 instructions.=bmi2');
  sl.Add('aes: AES instructions.=aes');
  sl.Add('pclmul: PCLMUL instructions.=pclmul');
  sl.Add('avx512vl: AVX512VL instructions.=avx512vl');
  sl.Add('avx512bw: AVX512BW instructions.=avx512bw');
  sl.Add('avx512dq: AVX512DQ instructions.=avx512dq');
  sl.Add('avx512cd: AVX512CD instructions.=avx512cd');
  sl.Add('avx512er: AVX512ER instructions.=avx512er');
  sl.Add('avx512pf: AVX512PF instructions.=avx512pf');
  sl.Add('avx512vbmi: AVX512VBMI instructions.=avx512vbmi');
  sl.Add('avx512ifma: AVX512IFMA instructions.=avx512ifma');
  sl.Add('avx5124vnniw: AVX5124VNNIW instructions.=avx5124vnniw');
  sl.Add('avx5124fmaps: AVX5124FMAPS instructions.=avx5124fmaps');
  sl.Add('avx512vpopcntdq: AVX512VPOPCNTDQ instructions.=avx512vpopcntdq');
  sl.Add('avx512vbmi2: AVX512VBMI2 instructions.=avx512vbmi2');
  sl.Add('gfni: GFNI instructions.=gfni');
  sl.Add('vpclmulqdq: VPCLMULQDQ instructions.=vpclmulqdq');
  sl.Add('avx512vnni: AVX512VNNI instructions.=avx512vnni');
  sl.Add('avx512bitalg: AVX512BITALG instructions.');

  AddOption(ID_COPT_BUILTINPROC, ID_COPT_GRP_CODEGEN, True, True, False, 0, '-m', sl);

  // Optimization
  sl := TStringList.Create;
  sl.Add('');
  sl.Add('Low=1');
  sl.Add('Med=2');
  sl.Add('High=3');
  sl.Add('Highest (fast)=fast');
  sl.Add('Size (s)=s');
  sl.Add('Debug (g)=g');
  AddOption(ID_COPT_OPTIMIZE, ID_COPT_GRP_CODEGEN, True, True, False, 0, '-O', sl);

  // 32bit/64bit
  sl := TStringList.Create;
  sl.Add('');
  sl.Add('32bit=m32');
  sl.Add('64bit=m64');
  AddOption(ID_COPT_PTRWIDTH, ID_COPT_GRP_CODEGEN, True, True, True, 0, '-', sl);

  // C++ Standards
  sl := TStringList.Create;
  sl.Add(''); // Passing nothing effectively lets the compiler decide
  sl.Add('ISO C90=c90');
  sl.Add('ISO C99=c99');
  sl.Add('ISO C++=c++98');
  sl.Add('ISO C++11=c++11');
  sl.Add('GNU C90=gnu90');
  sl.Add('GNU C99=gnu99');
  sl.Add('GNU C++=gnu++98');
  sl.Add('GNU C++11=gnu++11');
  sl.Add('GNU C++14=gnu++14');
  sl.Add('GNU C++17=gnu++17');
  sl.Add('GNU C++2a=gnu++2a');
  // Lapis++: newer standards. Appended (never inserted) because projects and compiler sets
  // store the index of the chosen entry. Draft spellings (c2x, c++2a, c++2b, c++2c) are used
  // where they are accepted by more compiler versions than the final names.
  sl.Add('ISO C11=c11');
  sl.Add('ISO C17=c17');
  sl.Add('ISO C23 (c2x)=c2x');
  sl.Add('GNU C11=gnu11');
  sl.Add('GNU C17=gnu17');
  sl.Add('ISO C++14=c++14');
  sl.Add('ISO C++17=c++17');
  sl.Add('ISO C++20 (c++2a)=c++2a');
  sl.Add('ISO C++23 (c++2b)=c++2b');
  sl.Add('GNU C++23 (gnu++2b)=gnu++2b');
  sl.Add('ISO C++26 (c++2c)=c++2c');
  sl.Add('GNU C++26 (gnu++2c)=gnu++2c');

  AddOption(ID_COPT_STD, ID_COPT_GRP_CODEGEN, True, True, False, 0, '-std=', sl);

  // Warnings
  AddOption(ID_COPT_WARNING, ID_COPT_GRP_WARN, True, True, False, 0, '-w', nil);
  AddOption(ID_COPT_WARNINGPLUS, ID_COPT_GRP_WARN, True, True, False, 0, '-Wall', nil);
  AddOption(ID_COPT_WARNINGEX, ID_COPT_GRP_WARN, True, True, False, 0, '-Wextra', nil);
  AddOption(ID_COPT_ISOCONFORM, ID_COPT_GRP_WARN, True, True, False, 0, '-pedantic', nil);
  AddOption(ID_COPT_SYNTAXONLY, ID_COPT_GRP_WARN, True, True, False, 0, '-fsyntax-only', nil);
  AddOption(ID_COPT_TREATASERROR, ID_COPT_GRP_WARN, True, True, False, 0, '-Werror', nil);
  AddOption(ID_COPT_FAILONFIRST, ID_COPT_GRP_WARN, True, True, False, 0, '-Wfatal-errors', nil);

  // Profiling
  AddOption(ID_COPT_PROFILE, ID_COPT_PROFILING, True, True, True, 0, '-pg', nil);

  // Linker
  AddOption(ID_COPT_OBJC, ID_COPT_LINKERTAB, False, False, True, 0, '-lobjc', nil);
  AddOption(ID_COPT_DEBUG, ID_COPT_LINKERTAB, True, True, True, 0, '-g3', nil);
  AddOption(ID_COPT_NOLIBS, ID_COPT_LINKERTAB, True, True, True, 0, '-nostdlib', nil);
  AddOption(ID_COPT_WIN32, ID_COPT_LINKERTAB, True, True, True, 0, '-mwindows', nil);
  AddOption(ID_COPT_STRIP, ID_COPT_LINKERTAB, False, False, True, 0, '-s', nil);

  // Make
  sl := TStringList.Create;
  sl.Add(''); // /!\ Must contain a starting empty value in order to do not have always to pass the parameter
  sl.Add('1 Thread=1');
  for CPUNumber := 2 to {$IFDEF FPC}TThread.ProcessorCount{$ELSE}System.CPUCount{$ENDIF} do begin
    sl.Add(CPUNumber.ToString + ' Threads=' + CPUNumber.ToString);
  end;
  sl.Add('Auto=');
  AddOption(ID_MAKEOPT_JOBS, ID_COPT_GRP_MAKE, False, False, False, 0, '-j', sl);

  // Output
  AddOption(ID_COPT_MEM, ID_COPT_GRP_OUTPUT, True, True, False, 0, '-fverbose-asm', nil);
  AddOption(ID_COPT_ASSEMBLY, ID_COPT_GRP_OUTPUT, True, True, False, 0, '-S', nil);
  AddOption(ID_COPT_PIPES, ID_COPT_GRP_OUTPUT, True, True, False, 0, '-pipe', nil);
end;
