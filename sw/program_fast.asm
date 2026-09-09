
program_fast.elf:     file format elf32-littleriscv


Disassembly of section .text:

00000000 <_start>:
   0:	20001117          	auipc	sp,0x20001
   4:	00010113          	mv	sp,sp
   8:	20000297          	auipc	t0,0x20000
   c:	ff828293          	addi	t0,t0,-8 # 20000000 <__bss_end>
  10:	20000317          	auipc	t1,0x20000
  14:	ff030313          	addi	t1,t1,-16 # 20000000 <__bss_end>
  18:	00001397          	auipc	t2,0x1
  1c:	e0438393          	addi	t2,t2,-508 # e1c <__data_load_start>
  20:	00628c63          	beq	t0,t1,38 <_start+0x38>
  24:	0003ae03          	lw	t3,0(t2)
  28:	01c2a023          	sw	t3,0(t0)
  2c:	00428293          	addi	t0,t0,4
  30:	00438393          	addi	t2,t2,4
  34:	fe62e8e3          	bltu	t0,t1,24 <_start+0x24>
  38:	20000297          	auipc	t0,0x20000
  3c:	fc828293          	addi	t0,t0,-56 # 20000000 <__bss_end>
  40:	20000317          	auipc	t1,0x20000
  44:	fc030313          	addi	t1,t1,-64 # 20000000 <__bss_end>
  48:	00628863          	beq	t0,t1,58 <_start+0x58>
  4c:	0002a023          	sw	zero,0(t0)
  50:	00428293          	addi	t0,t0,4
  54:	fe62ece3          	bltu	t0,t1,4c <_start+0x4c>
  58:	058000ef          	jal	b0 <main>
  5c:	0000006f          	j	5c <_start+0x5c>

00000060 <uart_print_nl>:
  60:	ff010113          	addi	sp,sp,-16 # 20000ff0 <__bss_end+0xff0>
  64:	00d00513          	li	a0,13
  68:	00112623          	sw	ra,12(sp)
  6c:	199000ef          	jal	a04 <uart_putc>
  70:	00c12083          	lw	ra,12(sp)
  74:	00a00513          	li	a0,10
  78:	01010113          	addi	sp,sp,16
  7c:	1890006f          	j	a04 <uart_putc>

00000080 <uart_print_separator>:
  80:	ff010113          	addi	sp,sp,-16
  84:	00812423          	sw	s0,8(sp)
  88:	00112623          	sw	ra,12(sp)
  8c:	02000413          	li	s0,32
  90:	03d00513          	li	a0,61
  94:	fff40413          	addi	s0,s0,-1
  98:	16d000ef          	jal	a04 <uart_putc>
  9c:	fe041ae3          	bnez	s0,90 <uart_print_separator+0x10>
  a0:	00812403          	lw	s0,8(sp)
  a4:	00c12083          	lw	ra,12(sp)
  a8:	01010113          	addi	sp,sp,16
  ac:	fb5ff06f          	j	60 <uart_print_nl>

000000b0 <main>:
  b0:	f8010113          	addi	sp,sp,-128
  b4:	800007b7          	lui	a5,0x80000
  b8:	00f00713          	li	a4,15
  bc:	06112e23          	sw	ra,124(sp)
  c0:	06812c23          	sw	s0,120(sp)
  c4:	06912a23          	sw	s1,116(sp)
  c8:	07212823          	sw	s2,112(sp)
  cc:	07312623          	sw	s3,108(sp)
  d0:	07412423          	sw	s4,104(sp)
  d4:	07512223          	sw	s5,100(sp)
  d8:	07612023          	sw	s6,96(sp)
  dc:	05712e23          	sw	s7,92(sp)
  e0:	05812c23          	sw	s8,88(sp)
  e4:	05912a23          	sw	s9,84(sp)
  e8:	05a12823          	sw	s10,80(sp)
  ec:	05b12623          	sw	s11,76(sp)
  f0:	00e7a023          	sw	a4,0(a5) # 80000000 <__stack_top+0x5ffff000>
  f4:	00478693          	addi	a3,a5,4
  f8:	00000713          	li	a4,0
  fc:	00100513          	li	a0,1
 100:	00400593          	li	a1,4
 104:	00e517b3          	sll	a5,a0,a4
 108:	00f6a023          	sw	a5,0(a3)
 10c:	00100793          	li	a5,1
 110:	00078613          	mv	a2,a5
 114:	fff78793          	addi	a5,a5,-1
 118:	fe061ce3          	bnez	a2,110 <main+0x60>
 11c:	00170713          	addi	a4,a4,1
 120:	feb712e3          	bne	a4,a1,104 <main+0x54>
 124:	80000737          	lui	a4,0x80000
 128:	00470713          	addi	a4,a4,4 # 80000004 <__stack_top+0x5ffff004>
 12c:	00200793          	li	a5,2
 130:	00100593          	li	a1,1
 134:	fff00613          	li	a2,-1
 138:	00f596b3          	sll	a3,a1,a5
 13c:	00d72023          	sw	a3,0(a4)
 140:	00100693          	li	a3,1
 144:	00068513          	mv	a0,a3
 148:	fff68693          	addi	a3,a3,-1
 14c:	fe051ce3          	bnez	a0,144 <main+0x94>
 150:	fff78793          	addi	a5,a5,-1
 154:	fec792e3          	bne	a5,a2,138 <main+0x88>
 158:	800007b7          	lui	a5,0x80000
 15c:	00f00713          	li	a4,15
 160:	00e7a223          	sw	a4,4(a5) # 80000004 <__stack_top+0x5ffff004>
 164:	00100793          	li	a5,1
 168:	00078413          	mv	s0,a5
 16c:	fff78793          	addi	a5,a5,-1
 170:	fe041ce3          	bnez	s0,168 <main+0xb8>
 174:	800009b7          	lui	s3,0x80000
 178:	0009a223          	sw	zero,4(s3) # 80000004 <__stack_top+0x5ffff004>
 17c:	f05ff0ef          	jal	80 <uart_print_separator>
 180:	05b00513          	li	a0,91
 184:	081000ef          	jal	a04 <uart_putc>
 188:	04200513          	li	a0,66
 18c:	079000ef          	jal	a04 <uart_putc>
 190:	04f00513          	li	a0,79
 194:	071000ef          	jal	a04 <uart_putc>
 198:	04f00513          	li	a0,79
 19c:	069000ef          	jal	a04 <uart_putc>
 1a0:	05400513          	li	a0,84
 1a4:	061000ef          	jal	a04 <uart_putc>
 1a8:	05d00513          	li	a0,93
 1ac:	059000ef          	jal	a04 <uart_putc>
 1b0:	02000513          	li	a0,32
 1b4:	051000ef          	jal	a04 <uart_putc>
 1b8:	05000513          	li	a0,80
 1bc:	049000ef          	jal	a04 <uart_putc>
 1c0:	06900513          	li	a0,105
 1c4:	041000ef          	jal	a04 <uart_putc>
 1c8:	07000513          	li	a0,112
 1cc:	039000ef          	jal	a04 <uart_putc>
 1d0:	06500513          	li	a0,101
 1d4:	031000ef          	jal	a04 <uart_putc>
 1d8:	06c00513          	li	a0,108
 1dc:	029000ef          	jal	a04 <uart_putc>
 1e0:	06900513          	li	a0,105
 1e4:	021000ef          	jal	a04 <uart_putc>
 1e8:	06e00513          	li	a0,110
 1ec:	019000ef          	jal	a04 <uart_putc>
 1f0:	06500513          	li	a0,101
 1f4:	011000ef          	jal	a04 <uart_putc>
 1f8:	02000513          	li	a0,32
 1fc:	009000ef          	jal	a04 <uart_putc>
 200:	05200513          	li	a0,82
 204:	001000ef          	jal	a04 <uart_putc>
 208:	05600513          	li	a0,86
 20c:	7f8000ef          	jal	a04 <uart_putc>
 210:	03300513          	li	a0,51
 214:	7f0000ef          	jal	a04 <uart_putc>
 218:	03200513          	li	a0,50
 21c:	7e8000ef          	jal	a04 <uart_putc>
 220:	04900513          	li	a0,73
 224:	7e0000ef          	jal	a04 <uart_putc>
 228:	04d00513          	li	a0,77
 22c:	7d8000ef          	jal	a04 <uart_putc>
 230:	02000513          	li	a0,32
 234:	7d0000ef          	jal	a04 <uart_putc>
 238:	05300513          	li	a0,83
 23c:	7c8000ef          	jal	a04 <uart_putc>
 240:	06f00513          	li	a0,111
 244:	7c0000ef          	jal	a04 <uart_putc>
 248:	04300513          	li	a0,67
 24c:	7b8000ef          	jal	a04 <uart_putc>
 250:	02000513          	li	a0,32
 254:	7b0000ef          	jal	a04 <uart_putc>
 258:	07600513          	li	a0,118
 25c:	7a8000ef          	jal	a04 <uart_putc>
 260:	03200513          	li	a0,50
 264:	7a0000ef          	jal	a04 <uart_putc>
 268:	02e00513          	li	a0,46
 26c:	798000ef          	jal	a04 <uart_putc>
 270:	03000513          	li	a0,48
 274:	790000ef          	jal	a04 <uart_putc>
 278:	de9ff0ef          	jal	60 <uart_print_nl>
 27c:	e05ff0ef          	jal	80 <uart_print_separator>
 280:	05b00513          	li	a0,91
 284:	780000ef          	jal	a04 <uart_putc>
 288:	04700513          	li	a0,71
 28c:	778000ef          	jal	a04 <uart_putc>
 290:	05000513          	li	a0,80
 294:	770000ef          	jal	a04 <uart_putc>
 298:	04900513          	li	a0,73
 29c:	768000ef          	jal	a04 <uart_putc>
 2a0:	04f00513          	li	a0,79
 2a4:	760000ef          	jal	a04 <uart_putc>
 2a8:	05d00513          	li	a0,93
 2ac:	758000ef          	jal	a04 <uart_putc>
 2b0:	02000513          	li	a0,32
 2b4:	750000ef          	jal	a04 <uart_putc>
 2b8:	04c00513          	li	a0,76
 2bc:	748000ef          	jal	a04 <uart_putc>
 2c0:	04500513          	li	a0,69
 2c4:	740000ef          	jal	a04 <uart_putc>
 2c8:	04400513          	li	a0,68
 2cc:	738000ef          	jal	a04 <uart_putc>
 2d0:	02000513          	li	a0,32
 2d4:	730000ef          	jal	a04 <uart_putc>
 2d8:	07300513          	li	a0,115
 2dc:	728000ef          	jal	a04 <uart_putc>
 2e0:	06300513          	li	a0,99
 2e4:	720000ef          	jal	a04 <uart_putc>
 2e8:	06100513          	li	a0,97
 2ec:	718000ef          	jal	a04 <uart_putc>
 2f0:	06e00513          	li	a0,110
 2f4:	710000ef          	jal	a04 <uart_putc>
 2f8:	02000513          	li	a0,32
 2fc:	708000ef          	jal	a04 <uart_putc>
 300:	04f00513          	li	a0,79
 304:	700000ef          	jal	a04 <uart_putc>
 308:	80004937          	lui	s2,0x80004
 30c:	04b00513          	li	a0,75
 310:	01090913          	addi	s2,s2,16 # 80004010 <__stack_top+0x60003010>
 314:	6f0000ef          	jal	a04 <uart_putc>
 318:	80004a37          	lui	s4,0x80004
 31c:	d45ff0ef          	jal	60 <uart_print_nl>
 320:	00092023          	sw	zero,0(s2)
 324:	000a2023          	sw	zero,0(s4) # 80004000 <__stack_top+0x60003000>
 328:	000a2223          	sw	zero,4(s4)
 32c:	000a2783          	lw	a5,0(s4)
 330:	05b00513          	li	a0,91
 334:	00498993          	addi	s3,s3,4
 338:	00f12c23          	sw	a5,24(sp)
 33c:	01812783          	lw	a5,24(sp)
 340:	004a0493          	addi	s1,s4,4
 344:	6c0000ef          	jal	a04 <uart_putc>
 348:	04100513          	li	a0,65
 34c:	6b8000ef          	jal	a04 <uart_putc>
 350:	05800513          	li	a0,88
 354:	6b0000ef          	jal	a04 <uart_putc>
 358:	04900513          	li	a0,73
 35c:	6a8000ef          	jal	a04 <uart_putc>
 360:	03400513          	li	a0,52
 364:	6a0000ef          	jal	a04 <uart_putc>
 368:	05d00513          	li	a0,93
 36c:	698000ef          	jal	a04 <uart_putc>
 370:	02000513          	li	a0,32
 374:	690000ef          	jal	a04 <uart_putc>
 378:	04200513          	li	a0,66
 37c:	688000ef          	jal	a04 <uart_putc>
 380:	07500513          	li	a0,117
 384:	680000ef          	jal	a04 <uart_putc>
 388:	07300513          	li	a0,115
 38c:	678000ef          	jal	a04 <uart_putc>
 390:	02000513          	li	a0,32
 394:	670000ef          	jal	a04 <uart_putc>
 398:	07400513          	li	a0,116
 39c:	668000ef          	jal	a04 <uart_putc>
 3a0:	06500513          	li	a0,101
 3a4:	660000ef          	jal	a04 <uart_putc>
 3a8:	07300513          	li	a0,115
 3ac:	658000ef          	jal	a04 <uart_putc>
 3b0:	07400513          	li	a0,116
 3b4:	650000ef          	jal	a04 <uart_putc>
 3b8:	02000513          	li	a0,32
 3bc:	648000ef          	jal	a04 <uart_putc>
 3c0:	04f00513          	li	a0,79
 3c4:	640000ef          	jal	a04 <uart_putc>
 3c8:	04b00513          	li	a0,75
 3cc:	638000ef          	jal	a04 <uart_putc>
 3d0:	c91ff0ef          	jal	60 <uart_print_nl>
 3d4:	01000693          	li	a3,16
 3d8:	00092023          	sw	zero,0(s2)
 3dc:	008a2023          	sw	s0,0(s4)
 3e0:	0004a023          	sw	zero,0(s1)
 3e4:	0089a023          	sw	s0,0(s3)
 3e8:	00100793          	li	a5,1
 3ec:	00078713          	mv	a4,a5
 3f0:	fff78793          	addi	a5,a5,-1
 3f4:	fe071ce3          	bnez	a4,3ec <main+0x33c>
 3f8:	00140413          	addi	s0,s0,1
 3fc:	fcd41ee3          	bne	s0,a3,3d8 <main+0x328>
 400:	05b00513          	li	a0,91
 404:	600000ef          	jal	a04 <uart_putc>
 408:	05300513          	li	a0,83
 40c:	5f8000ef          	jal	a04 <uart_putc>
 410:	04500513          	li	a0,69
 414:	5f0000ef          	jal	a04 <uart_putc>
 418:	04700513          	li	a0,71
 41c:	5e8000ef          	jal	a04 <uart_putc>
 420:	03700513          	li	a0,55
 424:	5e0000ef          	jal	a04 <uart_putc>
 428:	05d00513          	li	a0,93
 42c:	5d8000ef          	jal	a04 <uart_putc>
 430:	02000513          	li	a0,32
 434:	5d0000ef          	jal	a04 <uart_putc>
 438:	04400513          	li	a0,68
 43c:	5c8000ef          	jal	a04 <uart_putc>
 440:	06900513          	li	a0,105
 444:	5c0000ef          	jal	a04 <uart_putc>
 448:	07300513          	li	a0,115
 44c:	5b8000ef          	jal	a04 <uart_putc>
 450:	07000513          	li	a0,112
 454:	5b0000ef          	jal	a04 <uart_putc>
 458:	06c00513          	li	a0,108
 45c:	5a8000ef          	jal	a04 <uart_putc>
 460:	06100513          	li	a0,97
 464:	5a0000ef          	jal	a04 <uart_putc>
 468:	07900513          	li	a0,121
 46c:	598000ef          	jal	a04 <uart_putc>
 470:	02000513          	li	a0,32
 474:	590000ef          	jal	a04 <uart_putc>
 478:	04f00513          	li	a0,79
 47c:	588000ef          	jal	a04 <uart_putc>
 480:	04b00513          	li	a0,75
 484:	580000ef          	jal	a04 <uart_putc>
 488:	bd9ff0ef          	jal	60 <uart_print_nl>
 48c:	05b00513          	li	a0,91
 490:	574000ef          	jal	a04 <uart_putc>
 494:	04e00513          	li	a0,78
 498:	56c000ef          	jal	a04 <uart_putc>
 49c:	05000513          	li	a0,80
 4a0:	564000ef          	jal	a04 <uart_putc>
 4a4:	05500513          	li	a0,85
 4a8:	55c000ef          	jal	a04 <uart_putc>
 4ac:	05d00513          	li	a0,93
 4b0:	554000ef          	jal	a04 <uart_putc>
 4b4:	02000513          	li	a0,32
 4b8:	54c000ef          	jal	a04 <uart_putc>
 4bc:	04d00513          	li	a0,77
 4c0:	544000ef          	jal	a04 <uart_putc>
 4c4:	06100513          	li	a0,97
 4c8:	53c000ef          	jal	a04 <uart_putc>
 4cc:	07400513          	li	a0,116
 4d0:	534000ef          	jal	a04 <uart_putc>
 4d4:	07200513          	li	a0,114
 4d8:	52c000ef          	jal	a04 <uart_putc>
 4dc:	06900513          	li	a0,105
 4e0:	524000ef          	jal	a04 <uart_putc>
 4e4:	07800513          	li	a0,120
 4e8:	51c000ef          	jal	a04 <uart_putc>
 4ec:	02000513          	li	a0,32
 4f0:	514000ef          	jal	a04 <uart_putc>
 4f4:	03400513          	li	a0,52
 4f8:	50c000ef          	jal	a04 <uart_putc>
 4fc:	07800513          	li	a0,120
 500:	504000ef          	jal	a04 <uart_putc>
 504:	03400513          	li	a0,52
 508:	4fc000ef          	jal	a04 <uart_putc>
 50c:	02000513          	li	a0,32
 510:	4f4000ef          	jal	a04 <uart_putc>
 514:	06d00513          	li	a0,109
 518:	4ec000ef          	jal	a04 <uart_putc>
 51c:	07500513          	li	a0,117
 520:	4e4000ef          	jal	a04 <uart_putc>
 524:	06c00513          	li	a0,108
 528:	4dc000ef          	jal	a04 <uart_putc>
 52c:	02e00513          	li	a0,46
 530:	4d4000ef          	jal	a04 <uart_putc>
 534:	02e00513          	li	a0,46
 538:	4cc000ef          	jal	a04 <uart_putc>
 53c:	02e00513          	li	a0,46
 540:	4c4000ef          	jal	a04 <uart_putc>
 544:	b1dff0ef          	jal	60 <uart_print_nl>
 548:	800047b7          	lui	a5,0x80004
 54c:	0007a823          	sw	zero,16(a5) # 80004010 <__stack_top+0x60003010>
 550:	00c00713          	li	a4,12
 554:	800047b7          	lui	a5,0x80004
 558:	00e7a023          	sw	a4,0(a5) # 80004000 <__stack_top+0x60003000>
 55c:	0007a223          	sw	zero,4(a5)
 560:	00f00713          	li	a4,15
 564:	800007b7          	lui	a5,0x80000
 568:	00e7a223          	sw	a4,4(a5) # 80000004 <__stack_top+0x5ffff004>
 56c:	6c8000ef          	jal	c34 <npu_clear>
 570:	00000693          	li	a3,0
 574:	00300613          	li	a2,3
 578:	fff00593          	li	a1,-1
 57c:	00200513          	li	a0,2
 580:	6c8000ef          	jal	c48 <npu_load_weight_row>
 584:	00200693          	li	a3,2
 588:	fff00613          	li	a2,-1
 58c:	00300593          	li	a1,3
 590:	00000513          	li	a0,0
 594:	6b4000ef          	jal	c48 <npu_load_weight_row>
 598:	00100693          	li	a3,1
 59c:	00068613          	mv	a2,a3
 5a0:	00068593          	mv	a1,a3
 5a4:	00068513          	mv	a0,a3
 5a8:	6a0000ef          	jal	c48 <npu_load_weight_row>
 5ac:	00300693          	li	a3,3
 5b0:	00000613          	li	a2,0
 5b4:	00200593          	li	a1,2
 5b8:	fff00513          	li	a0,-1
 5bc:	68c000ef          	jal	c48 <npu_load_weight_row>
 5c0:	00200693          	li	a3,2
 5c4:	00700613          	li	a2,7
 5c8:	00300593          	li	a1,3
 5cc:	00500513          	li	a0,5
 5d0:	6d4000ef          	jal	ca4 <npu_set_activations>
 5d4:	80003737          	lui	a4,0x80003
 5d8:	00100693          	li	a3,1
 5dc:	0007a7b7          	lui	a5,0x7a
 5e0:	00d72023          	sw	a3,0(a4) # 80003000 <__stack_top+0x60002000>
 5e4:	12078793          	addi	a5,a5,288 # 7a120 <__data_load_start+0x79304>
 5e8:	00f12e23          	sw	a5,28(sp)
 5ec:	00470793          	addi	a5,a4,4
 5f0:	0007a703          	lw	a4,0(a5)
 5f4:	00277713          	andi	a4,a4,2
 5f8:	02070063          	beqz	a4,618 <main+0x568>
 5fc:	0240006f          	j	620 <main+0x570>
 600:	01c12703          	lw	a4,28(sp)
 604:	fff70713          	addi	a4,a4,-1
 608:	00e12e23          	sw	a4,28(sp)
 60c:	0007a703          	lw	a4,0(a5)
 610:	00277713          	andi	a4,a4,2
 614:	00071663          	bnez	a4,620 <main+0x570>
 618:	01c12703          	lw	a4,28(sp)
 61c:	fe0712e3          	bnez	a4,600 <main+0x550>
 620:	800037b7          	lui	a5,0x80003
 624:	0007a023          	sw	zero,0(a5) # 80003000 <__stack_top+0x60002000>
 628:	00000513          	li	a0,0
 62c:	6fc000ef          	jal	d28 <npu_read_result>
 630:	00050a93          	mv	s5,a0
 634:	00100513          	li	a0,1
 638:	03512023          	sw	s5,32(sp)
 63c:	6ec000ef          	jal	d28 <npu_read_result>
 640:	00a12423          	sw	a0,8(sp)
 644:	02a12223          	sw	a0,36(sp)
 648:	00200513          	li	a0,2
 64c:	6dc000ef          	jal	d28 <npu_read_result>
 650:	00050a13          	mv	s4,a0
 654:	00300513          	li	a0,3
 658:	03412423          	sw	s4,40(sp)
 65c:	6cc000ef          	jal	d28 <npu_read_result>
 660:	00700793          	li	a5,7
 664:	02f12823          	sw	a5,48(sp)
 668:	01100793          	li	a5,17
 66c:	02f12a23          	sw	a5,52(sp)
 670:	00600793          	li	a5,6
 674:	02f12c23          	sw	a5,56(sp)
 678:	01c00793          	li	a5,28
 67c:	00050493          	mv	s1,a0
 680:	02f12e23          	sw	a5,60(sp)
 684:	02a12623          	sw	a0,44(sp)
 688:	02010d13          	addi	s10,sp,32
 68c:	03010c93          	addi	s9,sp,48
 690:	03000993          	li	s3,48
 694:	00100b13          	li	s6,1
 698:	00900c13          	li	s8,9
 69c:	ffc00b93          	li	s7,-4
 6a0:	02000513          	li	a0,32
 6a4:	000d2403          	lw	s0,0(s10)
 6a8:	000cad83          	lw	s11,0(s9)
 6ac:	358000ef          	jal	a04 <uart_putc>
 6b0:	02000513          	li	a0,32
 6b4:	350000ef          	jal	a04 <uart_putc>
 6b8:	05200513          	li	a0,82
 6bc:	348000ef          	jal	a04 <uart_putc>
 6c0:	00098513          	mv	a0,s3
 6c4:	340000ef          	jal	a04 <uart_putc>
 6c8:	02000513          	li	a0,32
 6cc:	338000ef          	jal	a04 <uart_putc>
 6d0:	03d00513          	li	a0,61
 6d4:	330000ef          	jal	a04 <uart_putc>
 6d8:	02000513          	li	a0,32
 6dc:	328000ef          	jal	a04 <uart_putc>
 6e0:	03000513          	li	a0,48
 6e4:	320000ef          	jal	a04 <uart_putc>
 6e8:	07800513          	li	a0,120
 6ec:	318000ef          	jal	a04 <uart_putc>
 6f0:	01c00913          	li	s2,28
 6f4:	012457b3          	srl	a5,s0,s2
 6f8:	00f7f793          	andi	a5,a5,15
 6fc:	03778513          	addi	a0,a5,55
 700:	00fc6463          	bltu	s8,a5,708 <main+0x658>
 704:	03078513          	addi	a0,a5,48
 708:	ffc90913          	addi	s2,s2,-4
 70c:	2f8000ef          	jal	a04 <uart_putc>
 710:	ff7912e3          	bne	s2,s7,6f4 <main+0x644>
 714:	02000513          	li	a0,32
 718:	1fb40a63          	beq	s0,s11,90c <main+0x85c>
 71c:	2e8000ef          	jal	a04 <uart_putc>
 720:	05b00513          	li	a0,91
 724:	2e0000ef          	jal	a04 <uart_putc>
 728:	04600513          	li	a0,70
 72c:	2d8000ef          	jal	a04 <uart_putc>
 730:	04100513          	li	a0,65
 734:	2d0000ef          	jal	a04 <uart_putc>
 738:	04900513          	li	a0,73
 73c:	2c8000ef          	jal	a04 <uart_putc>
 740:	04c00513          	li	a0,76
 744:	2c0000ef          	jal	a04 <uart_putc>
 748:	05d00513          	li	a0,93
 74c:	2b8000ef          	jal	a04 <uart_putc>
 750:	02000513          	li	a0,32
 754:	2b0000ef          	jal	a04 <uart_putc>
 758:	06500513          	li	a0,101
 75c:	2a8000ef          	jal	a04 <uart_putc>
 760:	07800513          	li	a0,120
 764:	2a0000ef          	jal	a04 <uart_putc>
 768:	07000513          	li	a0,112
 76c:	298000ef          	jal	a04 <uart_putc>
 770:	03d00513          	li	a0,61
 774:	290000ef          	jal	a04 <uart_putc>
 778:	03000513          	li	a0,48
 77c:	288000ef          	jal	a04 <uart_putc>
 780:	07800513          	li	a0,120
 784:	280000ef          	jal	a04 <uart_putc>
 788:	01c00713          	li	a4,28
 78c:	00edd7b3          	srl	a5,s11,a4
 790:	00f7f793          	andi	a5,a5,15
 794:	03778513          	addi	a0,a5,55
 798:	00fc6463          	bltu	s8,a5,7a0 <main+0x6f0>
 79c:	03078513          	addi	a0,a5,48
 7a0:	00e12623          	sw	a4,12(sp)
 7a4:	260000ef          	jal	a04 <uart_putc>
 7a8:	00c12703          	lw	a4,12(sp)
 7ac:	ffc70713          	addi	a4,a4,-4
 7b0:	fd771ee3          	bne	a4,s7,78c <main+0x6dc>
 7b4:	00d00513          	li	a0,13
 7b8:	24c000ef          	jal	a04 <uart_putc>
 7bc:	00a00513          	li	a0,10
 7c0:	244000ef          	jal	a04 <uart_putc>
 7c4:	41b407b3          	sub	a5,s0,s11
 7c8:	00198993          	addi	s3,s3,1
 7cc:	0017b793          	seqz	a5,a5
 7d0:	0ff9f993          	zext.b	s3,s3
 7d4:	03400713          	li	a4,52
 7d8:	00fb7b33          	and	s6,s6,a5
 7dc:	004d0d13          	addi	s10,s10,4
 7e0:	004c8c93          	addi	s9,s9,4
 7e4:	eae99ee3          	bne	s3,a4,6a0 <main+0x5f0>
 7e8:	00812703          	lw	a4,8(sp)
 7ec:	800007b7          	lui	a5,0x80000
 7f0:	0ff4f493          	zext.b	s1,s1
 7f4:	0ff77413          	zext.b	s0,a4
 7f8:	00841413          	slli	s0,s0,0x8
 7fc:	00849493          	slli	s1,s1,0x8
 800:	0ffafa93          	zext.b	s5,s5
 804:	0ffa7a13          	zext.b	s4,s4
 808:	0007a223          	sw	zero,4(a5) # 80000004 <__stack_top+0x5ffff004>
 80c:	01546433          	or	s0,s0,s5
 810:	0144e4b3          	or	s1,s1,s4
 814:	120b1063          	bnez	s6,934 <main+0x884>
 818:	869ff0ef          	jal	80 <uart_print_separator>
 81c:	80004837          	lui	a6,0x80004
 820:	800048b7          	lui	a7,0x80004
 824:	80000537          	lui	a0,0x80000
 828:	80004fb7          	lui	t6,0x80004
 82c:	73777f37          	lui	t5,0x73777
 830:	80004eb7          	lui	t4,0x80004
 834:	01080813          	addi	a6,a6,16 # 80004010 <__stack_top+0x60003010>
 838:	00488893          	addi	a7,a7,4 # 80004004 <__stack_top+0x60003004>
 83c:	00450513          	addi	a0,a0,4 # 80000004 <__stack_top+0x5ffff004>
 840:	008f8f93          	addi	t6,t6,8 # 80004008 <__stack_top+0x60003008>
 844:	d6df0f13          	addi	t5,t5,-659 # 73776d6d <__stack_top+0x53775d6d>
 848:	00ce8e93          	addi	t4,t4,12 # 8000400c <__stack_top+0x6000300c>
 84c:	80004337          	lui	t1,0x80004
 850:	00500913          	li	s2,5
 854:	00100393          	li	t2,1
 858:	00a00293          	li	t0,10
 85c:	02000593          	li	a1,32
 860:	01000e13          	li	t3,16
 864:	00082023          	sw	zero,0(a6)
 868:	00832023          	sw	s0,0(t1) # 80004000 <__stack_top+0x60003000>
 86c:	0098a023          	sw	s1,0(a7)
 870:	01252023          	sw	s2,0(a0)
 874:	00100793          	li	a5,1
 878:	00078713          	mv	a4,a5
 87c:	fff78793          	addi	a5,a5,-1
 880:	fe071ce3          	bnez	a4,878 <main+0x7c8>
 884:	00100793          	li	a5,1
 888:	00078713          	mv	a4,a5
 88c:	fff78793          	addi	a5,a5,-1
 890:	fe071ce3          	bnez	a4,888 <main+0x7d8>
 894:	00782023          	sw	t2,0(a6)
 898:	01efa023          	sw	t5,0(t6)
 89c:	000ea023          	sw	zero,0(t4)
 8a0:	00552023          	sw	t0,0(a0)
 8a4:	00100793          	li	a5,1
 8a8:	00078713          	mv	a4,a5
 8ac:	fff78793          	addi	a5,a5,-1
 8b0:	fe071ce3          	bnez	a4,8a8 <main+0x7f8>
 8b4:	00100793          	li	a5,1
 8b8:	00078713          	mv	a4,a5
 8bc:	fff78793          	addi	a5,a5,-1
 8c0:	fe071ce3          	bnez	a4,8b8 <main+0x808>
 8c4:	00000613          	li	a2,0
 8c8:	00000793          	li	a5,0
 8cc:	00000713          	li	a4,0
 8d0:	00f616b3          	sll	a3,a2,a5
 8d4:	00478793          	addi	a5,a5,4
 8d8:	00d76733          	or	a4,a4,a3
 8dc:	feb79ae3          	bne	a5,a1,8d0 <main+0x820>
 8e0:	00082023          	sw	zero,0(a6)
 8e4:	00e32023          	sw	a4,0(t1)
 8e8:	00e8a023          	sw	a4,0(a7)
 8ec:	00c52023          	sw	a2,0(a0)
 8f0:	00100793          	li	a5,1
 8f4:	00078713          	mv	a4,a5
 8f8:	fff78793          	addi	a5,a5,-1
 8fc:	fe071ce3          	bnez	a4,8f4 <main+0x844>
 900:	00160613          	addi	a2,a2,1
 904:	fdc612e3          	bne	a2,t3,8c8 <main+0x818>
 908:	f5dff06f          	j	864 <main+0x7b4>
 90c:	0f8000ef          	jal	a04 <uart_putc>
 910:	05b00513          	li	a0,91
 914:	0f0000ef          	jal	a04 <uart_putc>
 918:	04f00513          	li	a0,79
 91c:	0e8000ef          	jal	a04 <uart_putc>
 920:	04b00513          	li	a0,75
 924:	0e0000ef          	jal	a04 <uart_putc>
 928:	05d00513          	li	a0,93
 92c:	0d8000ef          	jal	a04 <uart_putc>
 930:	e85ff06f          	j	7b4 <main+0x704>
 934:	05b00513          	li	a0,91
 938:	0cc000ef          	jal	a04 <uart_putc>
 93c:	05200513          	li	a0,82
 940:	0c4000ef          	jal	a04 <uart_putc>
 944:	04500513          	li	a0,69
 948:	0bc000ef          	jal	a04 <uart_putc>
 94c:	05300513          	li	a0,83
 950:	0b4000ef          	jal	a04 <uart_putc>
 954:	05500513          	li	a0,85
 958:	0ac000ef          	jal	a04 <uart_putc>
 95c:	04c00513          	li	a0,76
 960:	0a4000ef          	jal	a04 <uart_putc>
 964:	05400513          	li	a0,84
 968:	09c000ef          	jal	a04 <uart_putc>
 96c:	05d00513          	li	a0,93
 970:	094000ef          	jal	a04 <uart_putc>
 974:	02000513          	li	a0,32
 978:	08c000ef          	jal	a04 <uart_putc>
 97c:	04100513          	li	a0,65
 980:	084000ef          	jal	a04 <uart_putc>
 984:	04c00513          	li	a0,76
 988:	07c000ef          	jal	a04 <uart_putc>
 98c:	04c00513          	li	a0,76
 990:	074000ef          	jal	a04 <uart_putc>
 994:	02000513          	li	a0,32
 998:	06c000ef          	jal	a04 <uart_putc>
 99c:	05400513          	li	a0,84
 9a0:	064000ef          	jal	a04 <uart_putc>
 9a4:	04500513          	li	a0,69
 9a8:	05c000ef          	jal	a04 <uart_putc>
 9ac:	05300513          	li	a0,83
 9b0:	054000ef          	jal	a04 <uart_putc>
 9b4:	05400513          	li	a0,84
 9b8:	04c000ef          	jal	a04 <uart_putc>
 9bc:	05300513          	li	a0,83
 9c0:	044000ef          	jal	a04 <uart_putc>
 9c4:	02000513          	li	a0,32
 9c8:	03c000ef          	jal	a04 <uart_putc>
 9cc:	05000513          	li	a0,80
 9d0:	034000ef          	jal	a04 <uart_putc>
 9d4:	04100513          	li	a0,65
 9d8:	02c000ef          	jal	a04 <uart_putc>
 9dc:	05300513          	li	a0,83
 9e0:	024000ef          	jal	a04 <uart_putc>
 9e4:	05300513          	li	a0,83
 9e8:	01c000ef          	jal	a04 <uart_putc>
 9ec:	04500513          	li	a0,69
 9f0:	014000ef          	jal	a04 <uart_putc>
 9f4:	04400513          	li	a0,68
 9f8:	00c000ef          	jal	a04 <uart_putc>
 9fc:	e64ff0ef          	jal	60 <uart_print_nl>
 a00:	e19ff06f          	j	818 <main+0x768>

00000a04 <uart_putc>:
 a04:	80001737          	lui	a4,0x80001
 a08:	00870713          	addi	a4,a4,8 # 80001008 <__stack_top+0x60000008>
 a0c:	800016b7          	lui	a3,0x80001
 a10:	00072783          	lw	a5,0(a4)
 a14:	0087f793          	andi	a5,a5,8
 a18:	fe079ce3          	bnez	a5,a10 <uart_putc+0xc>
 a1c:	00a6a023          	sw	a0,0(a3) # 80001000 <__stack_top+0x60000000>
 a20:	00008067          	ret

00000a24 <uart_puts>:
 a24:	00054683          	lbu	a3,0(a0)
 a28:	02068663          	beqz	a3,a54 <uart_puts+0x30>
 a2c:	80001737          	lui	a4,0x80001
 a30:	00870713          	addi	a4,a4,8 # 80001008 <__stack_top+0x60000008>
 a34:	80001637          	lui	a2,0x80001
 a38:	00150513          	addi	a0,a0,1
 a3c:	00072783          	lw	a5,0(a4)
 a40:	0087f793          	andi	a5,a5,8
 a44:	fe079ce3          	bnez	a5,a3c <uart_puts+0x18>
 a48:	00d62023          	sw	a3,0(a2) # 80001000 <__stack_top+0x60000000>
 a4c:	00054683          	lbu	a3,0(a0)
 a50:	fe0694e3          	bnez	a3,a38 <uart_puts+0x14>
 a54:	00008067          	ret

00000a58 <uart_put_hex32>:
 a58:	80001737          	lui	a4,0x80001
 a5c:	00870713          	addi	a4,a4,8 # 80001008 <__stack_top+0x60000008>
 a60:	800016b7          	lui	a3,0x80001
 a64:	00072783          	lw	a5,0(a4)
 a68:	0087f793          	andi	a5,a5,8
 a6c:	fe079ce3          	bnez	a5,a64 <uart_put_hex32+0xc>
 a70:	03000793          	li	a5,48
 a74:	80001737          	lui	a4,0x80001
 a78:	00f6a023          	sw	a5,0(a3) # 80001000 <__stack_top+0x60000000>
 a7c:	00870713          	addi	a4,a4,8 # 80001008 <__stack_top+0x60000008>
 a80:	800016b7          	lui	a3,0x80001
 a84:	00072783          	lw	a5,0(a4)
 a88:	0087f793          	andi	a5,a5,8
 a8c:	fe079ce3          	bnez	a5,a84 <uart_put_hex32+0x2c>
 a90:	07800793          	li	a5,120
 a94:	80001737          	lui	a4,0x80001
 a98:	00f6a023          	sw	a5,0(a3) # 80001000 <__stack_top+0x60000000>
 a9c:	00870713          	addi	a4,a4,8 # 80001008 <__stack_top+0x60000008>
 aa0:	01c00693          	li	a3,28
 aa4:	00900893          	li	a7,9
 aa8:	80001837          	lui	a6,0x80001
 aac:	ffc00593          	li	a1,-4
 ab0:	00d557b3          	srl	a5,a0,a3
 ab4:	00f7f793          	andi	a5,a5,15
 ab8:	03778613          	addi	a2,a5,55
 abc:	00f8e463          	bltu	a7,a5,ac4 <uart_put_hex32+0x6c>
 ac0:	03078613          	addi	a2,a5,48
 ac4:	00072783          	lw	a5,0(a4)
 ac8:	0087f793          	andi	a5,a5,8
 acc:	fe079ce3          	bnez	a5,ac4 <uart_put_hex32+0x6c>
 ad0:	00c82023          	sw	a2,0(a6) # 80001000 <__stack_top+0x60000000>
 ad4:	ffc68693          	addi	a3,a3,-4
 ad8:	fcb69ce3          	bne	a3,a1,ab0 <uart_put_hex32+0x58>
 adc:	00008067          	ret

00000ae0 <uart_put_dec>:
 ae0:	0c054663          	bltz	a0,bac <uart_put_dec+0xcc>
 ae4:	80001737          	lui	a4,0x80001
 ae8:	00870713          	addi	a4,a4,8 # 80001008 <__stack_top+0x60000008>
 aec:	800016b7          	lui	a3,0x80001
 af0:	00051e63          	bnez	a0,b0c <uart_put_dec+0x2c>
 af4:	00072783          	lw	a5,0(a4)
 af8:	0087f793          	andi	a5,a5,8
 afc:	fe079ce3          	bnez	a5,af4 <uart_put_dec+0x14>
 b00:	03000793          	li	a5,48
 b04:	00f6a023          	sw	a5,0(a3) # 80001000 <__stack_top+0x60000000>
 b08:	00008067          	ret
 b0c:	00000893          	li	a7,0
 b10:	ff010113          	addi	sp,sp,-16
 b14:	ccccd837          	lui	a6,0xccccd
 b18:	ccd80813          	addi	a6,a6,-819 # cccccccd <__stack_top+0xacccbccd>
 b1c:	00000693          	li	a3,0
 b20:	00410613          	addi	a2,sp,4
 b24:	030537b3          	mulhu	a5,a0,a6
 b28:	00168693          	addi	a3,a3,1
 b2c:	00d605b3          	add	a1,a2,a3
 b30:	0037d793          	srli	a5,a5,0x3
 b34:	00279713          	slli	a4,a5,0x2
 b38:	00f70733          	add	a4,a4,a5
 b3c:	00171713          	slli	a4,a4,0x1
 b40:	40e50533          	sub	a0,a0,a4
 b44:	03050713          	addi	a4,a0,48
 b48:	fee58fa3          	sb	a4,-1(a1)
 b4c:	00078513          	mv	a0,a5
 b50:	fc079ae3          	bnez	a5,b24 <uart_put_dec+0x44>
 b54:	02088263          	beqz	a7,b78 <uart_put_dec+0x98>
 b58:	80001737          	lui	a4,0x80001
 b5c:	00870713          	addi	a4,a4,8 # 80001008 <__stack_top+0x60000008>
 b60:	800015b7          	lui	a1,0x80001
 b64:	00072783          	lw	a5,0(a4)
 b68:	0087f793          	andi	a5,a5,8
 b6c:	fe079ce3          	bnez	a5,b64 <uart_put_dec+0x84>
 b70:	02d00793          	li	a5,45
 b74:	00f5a023          	sw	a5,0(a1) # 80001000 <__stack_top+0x60000000>
 b78:	80001737          	lui	a4,0x80001
 b7c:	00d606b3          	add	a3,a2,a3
 b80:	00870713          	addi	a4,a4,8 # 80001008 <__stack_top+0x60000008>
 b84:	80001537          	lui	a0,0x80001
 b88:	fff6c583          	lbu	a1,-1(a3)
 b8c:	00072783          	lw	a5,0(a4)
 b90:	0087f793          	andi	a5,a5,8
 b94:	fe079ce3          	bnez	a5,b8c <uart_put_dec+0xac>
 b98:	00b52023          	sw	a1,0(a0) # 80001000 <__stack_top+0x60000000>
 b9c:	fff68693          	addi	a3,a3,-1
 ba0:	fed614e3          	bne	a2,a3,b88 <uart_put_dec+0xa8>
 ba4:	01010113          	addi	sp,sp,16
 ba8:	00008067          	ret
 bac:	40a00533          	neg	a0,a0
 bb0:	00100893          	li	a7,1
 bb4:	f5dff06f          	j	b10 <uart_put_dec+0x30>

00000bb8 <uart_newline>:
 bb8:	80001737          	lui	a4,0x80001
 bbc:	00870713          	addi	a4,a4,8 # 80001008 <__stack_top+0x60000008>
 bc0:	800016b7          	lui	a3,0x80001
 bc4:	00072783          	lw	a5,0(a4)
 bc8:	0087f793          	andi	a5,a5,8
 bcc:	fe079ce3          	bnez	a5,bc4 <uart_newline+0xc>
 bd0:	00d00793          	li	a5,13
 bd4:	80001737          	lui	a4,0x80001
 bd8:	00f6a023          	sw	a5,0(a3) # 80001000 <__stack_top+0x60000000>
 bdc:	00870713          	addi	a4,a4,8 # 80001008 <__stack_top+0x60000008>
 be0:	800016b7          	lui	a3,0x80001
 be4:	00072783          	lw	a5,0(a4)
 be8:	0087f793          	andi	a5,a5,8
 bec:	fe079ce3          	bnez	a5,be4 <uart_newline+0x2c>
 bf0:	00a00793          	li	a5,10
 bf4:	00f6a023          	sw	a5,0(a3) # 80001000 <__stack_top+0x60000000>
 bf8:	00008067          	ret

00000bfc <uart_rx_ready>:
 bfc:	800017b7          	lui	a5,0x80001
 c00:	0087a503          	lw	a0,8(a5) # 80001008 <__stack_top+0x60000008>
 c04:	00155513          	srli	a0,a0,0x1
 c08:	00157513          	andi	a0,a0,1
 c0c:	00008067          	ret

00000c10 <uart_getc>:
 c10:	80001737          	lui	a4,0x80001
 c14:	00870713          	addi	a4,a4,8 # 80001008 <__stack_top+0x60000008>
 c18:	00072783          	lw	a5,0(a4)
 c1c:	0027f793          	andi	a5,a5,2
 c20:	fe078ce3          	beqz	a5,c18 <uart_getc+0x8>
 c24:	800017b7          	lui	a5,0x80001
 c28:	0047a503          	lw	a0,4(a5) # 80001004 <__stack_top+0x60000004>
 c2c:	0ff57513          	zext.b	a0,a0
 c30:	00008067          	ret

00000c34 <npu_clear>:
 c34:	800037b7          	lui	a5,0x80003
 c38:	00400713          	li	a4,4
 c3c:	00e7a023          	sw	a4,0(a5) # 80003000 <__stack_top+0x60002000>
 c40:	0007a023          	sw	zero,0(a5)
 c44:	00008067          	ret

00000c48 <npu_load_weight_row>:
 c48:	0ff67613          	zext.b	a2,a2
 c4c:	01061613          	slli	a2,a2,0x10
 c50:	0ff5f593          	zext.b	a1,a1
 c54:	01869693          	slli	a3,a3,0x18
 c58:	00859593          	slli	a1,a1,0x8
 c5c:	00c6e6b3          	or	a3,a3,a2
 c60:	00b6e6b3          	or	a3,a3,a1
 c64:	0ff57513          	zext.b	a0,a0
 c68:	800037b7          	lui	a5,0x80003
 c6c:	00a6e6b3          	or	a3,a3,a0
 c70:	00d7a423          	sw	a3,8(a5) # 80003008 <__stack_top+0x60002008>
 c74:	00200713          	li	a4,2
 c78:	800037b7          	lui	a5,0x80003
 c7c:	00e7a023          	sw	a4,0(a5) # 80003000 <__stack_top+0x60002000>
 c80:	0007a023          	sw	zero,0(a5)
 c84:	00008067          	ret

00000c88 <npu_load_weight_raw>:
 c88:	800037b7          	lui	a5,0x80003
 c8c:	00a7a423          	sw	a0,8(a5) # 80003008 <__stack_top+0x60002008>
 c90:	00200713          	li	a4,2
 c94:	800037b7          	lui	a5,0x80003
 c98:	00e7a023          	sw	a4,0(a5) # 80003000 <__stack_top+0x60002000>
 c9c:	0007a023          	sw	zero,0(a5)
 ca0:	00008067          	ret

00000ca4 <npu_set_activations>:
 ca4:	0ff67613          	zext.b	a2,a2
 ca8:	01061613          	slli	a2,a2,0x10
 cac:	0ff5f593          	zext.b	a1,a1
 cb0:	01869693          	slli	a3,a3,0x18
 cb4:	00859593          	slli	a1,a1,0x8
 cb8:	00c6e6b3          	or	a3,a3,a2
 cbc:	00b6e6b3          	or	a3,a3,a1
 cc0:	0ff57513          	zext.b	a0,a0
 cc4:	800037b7          	lui	a5,0x80003
 cc8:	00a6e6b3          	or	a3,a3,a0
 ccc:	00d7a623          	sw	a3,12(a5) # 8000300c <__stack_top+0x6000200c>
 cd0:	00008067          	ret

00000cd4 <npu_enable>:
 cd4:	800037b7          	lui	a5,0x80003
 cd8:	00100713          	li	a4,1
 cdc:	00e7a023          	sw	a4,0(a5) # 80003000 <__stack_top+0x60002000>
 ce0:	00008067          	ret

00000ce4 <npu_disable>:
 ce4:	800037b7          	lui	a5,0x80003
 ce8:	0007a023          	sw	zero,0(a5) # 80003000 <__stack_top+0x60002000>
 cec:	00008067          	ret

00000cf0 <npu_wait_done>:
 cf0:	80003737          	lui	a4,0x80003
 cf4:	00470713          	addi	a4,a4,4 # 80003004 <__stack_top+0x60002004>
 cf8:	00072783          	lw	a5,0(a4)
 cfc:	0027f793          	andi	a5,a5,2
 d00:	fe078ce3          	beqz	a5,cf8 <npu_wait_done+0x8>
 d04:	00008067          	ret

00000d08 <npu_compute>:
 d08:	800037b7          	lui	a5,0x80003
 d0c:	00100693          	li	a3,1
 d10:	00d7a023          	sw	a3,0(a5) # 80003000 <__stack_top+0x60002000>
 d14:	00478713          	addi	a4,a5,4
 d18:	00072783          	lw	a5,0(a4)
 d1c:	0027f793          	andi	a5,a5,2
 d20:	fe078ce3          	beqz	a5,d18 <npu_compute+0x10>
 d24:	00008067          	ret

00000d28 <npu_read_result>:
 d28:	800037b7          	lui	a5,0x80003
 d2c:	01078793          	addi	a5,a5,16 # 80003010 <__stack_top+0x60002010>
 d30:	00251513          	slli	a0,a0,0x2
 d34:	00f50533          	add	a0,a0,a5
 d38:	00052503          	lw	a0,0(a0)
 d3c:	00008067          	ret

00000d40 <npu_matmul_4x4>:
 d40:	800038b7          	lui	a7,0x80003
 d44:	00400793          	li	a5,4
 d48:	00f8a023          	sw	a5,0(a7) # 80003000 <__stack_top+0x60002000>
 d4c:	0008a023          	sw	zero,0(a7)
 d50:	00c50793          	addi	a5,a0,12
 d54:	00888e13          	addi	t3,a7,8
 d58:	ffc50513          	addi	a0,a0,-4
 d5c:	00200e93          	li	t4,2
 d60:	0017c803          	lbu	a6,1(a5)
 d64:	0007c303          	lbu	t1,0(a5)
 d68:	0027c683          	lbu	a3,2(a5)
 d6c:	0037c703          	lbu	a4,3(a5)
 d70:	00881813          	slli	a6,a6,0x8
 d74:	00686833          	or	a6,a6,t1
 d78:	01069693          	slli	a3,a3,0x10
 d7c:	0106e6b3          	or	a3,a3,a6
 d80:	01871713          	slli	a4,a4,0x18
 d84:	00d76733          	or	a4,a4,a3
 d88:	00ee2023          	sw	a4,0(t3)
 d8c:	01d8a023          	sw	t4,0(a7)
 d90:	0008a023          	sw	zero,0(a7)
 d94:	ffc78793          	addi	a5,a5,-4
 d98:	fcf514e3          	bne	a0,a5,d60 <npu_matmul_4x4+0x20>
 d9c:	0015c683          	lbu	a3,1(a1)
 da0:	0005c503          	lbu	a0,0(a1)
 da4:	0025c703          	lbu	a4,2(a1)
 da8:	0035c783          	lbu	a5,3(a1)
 dac:	00869693          	slli	a3,a3,0x8
 db0:	00a6e6b3          	or	a3,a3,a0
 db4:	01071713          	slli	a4,a4,0x10
 db8:	00d76733          	or	a4,a4,a3
 dbc:	01879793          	slli	a5,a5,0x18
 dc0:	00e7e7b3          	or	a5,a5,a4
 dc4:	800036b7          	lui	a3,0x80003
 dc8:	00f6a623          	sw	a5,12(a3) # 8000300c <__stack_top+0x6000200c>
 dcc:	00100793          	li	a5,1
 dd0:	00f8a023          	sw	a5,0(a7)
 dd4:	00468713          	addi	a4,a3,4
 dd8:	00072783          	lw	a5,0(a4)
 ddc:	0027f793          	andi	a5,a5,2
 de0:	fe078ce3          	beqz	a5,dd8 <npu_matmul_4x4+0x98>
 de4:	800037b7          	lui	a5,0x80003
 de8:	0107a703          	lw	a4,16(a5) # 80003010 <__stack_top+0x60002010>
 dec:	800037b7          	lui	a5,0x80003
 df0:	00e62023          	sw	a4,0(a2)
 df4:	0147a703          	lw	a4,20(a5) # 80003014 <__stack_top+0x60002014>
 df8:	800037b7          	lui	a5,0x80003
 dfc:	00e62223          	sw	a4,4(a2)
 e00:	0187a703          	lw	a4,24(a5) # 80003018 <__stack_top+0x60002018>
 e04:	800037b7          	lui	a5,0x80003
 e08:	01c78793          	addi	a5,a5,28 # 8000301c <__stack_top+0x6000201c>
 e0c:	00e62423          	sw	a4,8(a2)
 e10:	0007a783          	lw	a5,0(a5)
 e14:	00f62623          	sw	a5,12(a2)
 e18:	00008067          	ret
