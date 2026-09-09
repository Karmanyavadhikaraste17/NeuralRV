
program.elf:     file format elf32-littleriscv


Disassembly of section .text:

00000000 <_start>:
   0:	20001117          	auipc	sp,0x20001
   4:	00010113          	mv	sp,sp
   8:	20000297          	auipc	t0,0x20000
   c:	ff828293          	addi	t0,t0,-8 # 20000000 <__bss_end>
  10:	20000317          	auipc	t1,0x20000
  14:	ff030313          	addi	t1,t1,-16 # 20000000 <__bss_end>
  18:	00001397          	auipc	t2,0x1
  1c:	92838393          	addi	t2,t2,-1752 # 940 <__data_load_start>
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
  58:	04c000ef          	jal	a4 <main>
  5c:	0000006f          	j	5c <_start+0x5c>

00000060 <uart_print_str>:
  60:	ff010113          	addi	sp,sp,-16 # 20000ff0 <__bss_end+0xff0>
  64:	00812423          	sw	s0,8(sp)
  68:	00112623          	sw	ra,12(sp)
  6c:	00050413          	mv	s0,a0
  70:	00054503          	lbu	a0,0(a0)
  74:	00050a63          	beqz	a0,88 <uart_print_str+0x28>
  78:	00140413          	addi	s0,s0,1
  7c:	388000ef          	jal	404 <uart_putc>
  80:	00044503          	lbu	a0,0(s0)
  84:	fe051ae3          	bnez	a0,78 <uart_print_str+0x18>
  88:	00d00513          	li	a0,13
  8c:	378000ef          	jal	404 <uart_putc>
  90:	00812403          	lw	s0,8(sp)
  94:	00c12083          	lw	ra,12(sp)
  98:	00a00513          	li	a0,10
  9c:	01010113          	addi	sp,sp,16
  a0:	3640006f          	j	404 <uart_putc>

000000a4 <main>:
  a4:	fb010113          	addi	sp,sp,-80
  a8:	04112623          	sw	ra,76(sp)
  ac:	800007b7          	lui	a5,0x80000
  b0:	04812423          	sw	s0,72(sp)
  b4:	04912223          	sw	s1,68(sp)
  b8:	05212023          	sw	s2,64(sp)
  bc:	03312e23          	sw	s3,60(sp)
  c0:	00f00913          	li	s2,15
  c4:	00001437          	lui	s0,0x1
  c8:	03412c23          	sw	s4,56(sp)
  cc:	03512a23          	sw	s5,52(sp)
  d0:	03612823          	sw	s6,48(sp)
  d4:	03712623          	sw	s7,44(sp)
  d8:	03812423          	sw	s8,40(sp)
  dc:	03912223          	sw	s9,36(sp)
  e0:	03a12023          	sw	s10,32(sp)
  e4:	0127a023          	sw	s2,0(a5) # 80000000 <__stack_top+0x5ffff000>
  e8:	88c40513          	addi	a0,s0,-1908 # 88c <npu_matmul_4x4+0x15c>
  ec:	f75ff0ef          	jal	60 <uart_print_str>
  f0:	00001537          	lui	a0,0x1
  f4:	8b050513          	addi	a0,a0,-1872 # 8b0 <npu_matmul_4x4+0x180>
  f8:	f69ff0ef          	jal	60 <uart_print_str>
  fc:	88c40513          	addi	a0,s0,-1908
 100:	f61ff0ef          	jal	60 <uart_print_str>
 104:	00001537          	lui	a0,0x1
 108:	8d050513          	addi	a0,a0,-1840 # 8d0 <npu_matmul_4x4+0x1a0>
 10c:	f55ff0ef          	jal	60 <uart_print_str>
 110:	800044b7          	lui	s1,0x80004
 114:	00001537          	lui	a0,0x1
 118:	0004a423          	sw	zero,8(s1) # 80004008 <__stack_top+0x60003008>
 11c:	0004a223          	sw	zero,4(s1)
 120:	0004a023          	sw	zero,0(s1)
 124:	8e450513          	addi	a0,a0,-1820 # 8e4 <npu_matmul_4x4+0x1b4>
 128:	f39ff0ef          	jal	60 <uart_print_str>
 12c:	00001537          	lui	a0,0x1
 130:	8f850513          	addi	a0,a0,-1800 # 8f8 <npu_matmul_4x4+0x1c8>
 134:	f2dff0ef          	jal	60 <uart_print_str>
 138:	00c00713          	li	a4,12
 13c:	00e4a023          	sw	a4,0(s1)
 140:	0004a423          	sw	zero,8(s1)
 144:	0004a223          	sw	zero,4(s1)
 148:	800007b7          	lui	a5,0x80000
 14c:	0127a223          	sw	s2,4(a5) # 80000004 <__stack_top+0x5ffff004>
 150:	00000713          	li	a4,0
 154:	00300793          	li	a5,3
 158:	00200693          	li	a3,2
 15c:	fff00613          	li	a2,-1
 160:	00000593          	li	a1,0
 164:	00000513          	li	a0,0
 168:	4cc000ef          	jal	634 <npu_load_weight_row>
 16c:	00100793          	li	a5,1
 170:	00078713          	mv	a4,a5
 174:	00078693          	mv	a3,a5
 178:	00078613          	mv	a2,a5
 17c:	00078593          	mv	a1,a5
 180:	00000513          	li	a0,0
 184:	4b0000ef          	jal	634 <npu_load_weight_row>
 188:	00200793          	li	a5,2
 18c:	00078593          	mv	a1,a5
 190:	fff00713          	li	a4,-1
 194:	00300693          	li	a3,3
 198:	00000613          	li	a2,0
 19c:	00000513          	li	a0,0
 1a0:	494000ef          	jal	634 <npu_load_weight_row>
 1a4:	00300713          	li	a4,3
 1a8:	00000793          	li	a5,0
 1ac:	00070593          	mv	a1,a4
 1b0:	fff00693          	li	a3,-1
 1b4:	00200613          	li	a2,2
 1b8:	00000513          	li	a0,0
 1bc:	478000ef          	jal	634 <npu_load_weight_row>
 1c0:	00a00693          	li	a3,10
 1c4:	00068613          	mv	a2,a3
 1c8:	00068593          	mv	a1,a3
 1cc:	00500713          	li	a4,5
 1d0:	00000513          	li	a0,0
 1d4:	4a0000ef          	jal	674 <npu_set_activations>
 1d8:	fce00613          	li	a2,-50
 1dc:	00000593          	li	a1,0
 1e0:	00000513          	li	a0,0
 1e4:	4cc000ef          	jal	6b0 <npu_set_bias>
 1e8:	fec00613          	li	a2,-20
 1ec:	00100593          	li	a1,1
 1f0:	00000513          	li	a0,0
 1f4:	4bc000ef          	jal	6b0 <npu_set_bias>
 1f8:	00500613          	li	a2,5
 1fc:	00200593          	li	a1,2
 200:	00000513          	li	a0,0
 204:	4ac000ef          	jal	6b0 <npu_set_bias>
 208:	00000613          	li	a2,0
 20c:	00300593          	li	a1,3
 210:	00000513          	li	a0,0
 214:	49c000ef          	jal	6b0 <npu_set_bias>
 218:	00100613          	li	a2,1
 21c:	00060593          	mv	a1,a2
 220:	00000513          	li	a0,0
 224:	4ac000ef          	jal	6d0 <npu_launch>
 228:	00010913          	mv	s2,sp
 22c:	4cc000ef          	jal	6f8 <npu_wait_done>
 230:	00010493          	mv	s1,sp
 234:	00000413          	li	s0,0
 238:	00400993          	li	s3,4
 23c:	00040593          	mv	a1,s0
 240:	00000513          	li	a0,0
 244:	4cc000ef          	jal	710 <npu_read_result>
 248:	00a4a023          	sw	a0,0(s1)
 24c:	00140413          	addi	s0,s0,1
 250:	00448493          	addi	s1,s1,4
 254:	ff3414e3          	bne	s0,s3,23c <main+0x198>
 258:	00f00793          	li	a5,15
 25c:	00f12a23          	sw	a5,20(sp)
 260:	02300793          	li	a5,35
 264:	00f12c23          	sw	a5,24(sp)
 268:	000014b7          	lui	s1,0x1
 26c:	02800793          	li	a5,40
 270:	00f12e23          	sw	a5,28(sp)
 274:	00012823          	sw	zero,16(sp)
 278:	88b48493          	addi	s1,s1,-1909 # 88b <npu_matmul_4x4+0x15b>
 27c:	01010b13          	addi	s6,sp,16
 280:	03000413          	li	s0,48
 284:	00100b93          	li	s7,1
 288:	00001cb7          	lui	s9,0x1
 28c:	00001c37          	lui	s8,0x1
 290:	00900a93          	li	s5,9
 294:	ffc00a13          	li	s4,-4
 298:	02000513          	li	a0,32
 29c:	168000ef          	jal	404 <uart_putc>
 2a0:	05200513          	li	a0,82
 2a4:	160000ef          	jal	404 <uart_putc>
 2a8:	00040513          	mv	a0,s0
 2ac:	158000ef          	jal	404 <uart_putc>
 2b0:	03d00513          	li	a0,61
 2b4:	150000ef          	jal	404 <uart_putc>
 2b8:	03000513          	li	a0,48
 2bc:	00092983          	lw	s3,0(s2)
 2c0:	144000ef          	jal	404 <uart_putc>
 2c4:	07800513          	li	a0,120
 2c8:	13c000ef          	jal	404 <uart_putc>
 2cc:	01c00d13          	li	s10,28
 2d0:	01a9d7b3          	srl	a5,s3,s10
 2d4:	00f7f793          	andi	a5,a5,15
 2d8:	03778513          	addi	a0,a5,55
 2dc:	00fae463          	bltu	s5,a5,2e4 <main+0x240>
 2e0:	03078513          	addi	a0,a5,48
 2e4:	ffcd0d13          	addi	s10,s10,-4
 2e8:	11c000ef          	jal	404 <uart_putc>
 2ec:	ff4d12e3          	bne	s10,s4,2d0 <main+0x22c>
 2f0:	000b2783          	lw	a5,0(s6)
 2f4:	02000513          	li	a0,32
 2f8:	884c0d13          	addi	s10,s8,-1916 # 884 <npu_matmul_4x4+0x154>
 2fc:	0ef98663          	beq	s3,a5,3e8 <main+0x344>
 300:	001d0d13          	addi	s10,s10,1
 304:	100000ef          	jal	404 <uart_putc>
 308:	000d4503          	lbu	a0,0(s10)
 30c:	fe9d1ae3          	bne	s10,s1,300 <main+0x25c>
 310:	00d00513          	li	a0,13
 314:	0f0000ef          	jal	404 <uart_putc>
 318:	00a00513          	li	a0,10
 31c:	0e8000ef          	jal	404 <uart_putc>
 320:	00000b93          	li	s7,0
 324:	00140413          	addi	s0,s0,1
 328:	0ff47413          	zext.b	s0,s0
 32c:	03400793          	li	a5,52
 330:	00490913          	addi	s2,s2,4
 334:	004b0b13          	addi	s6,s6,4
 338:	f6f410e3          	bne	s0,a5,298 <main+0x1f4>
 33c:	800007b7          	lui	a5,0x80000
 340:	0007a223          	sw	zero,4(a5) # 80000004 <__stack_top+0x5ffff004>
 344:	0a0b9863          	bnez	s7,3f4 <main+0x350>
 348:	80000337          	lui	t1,0x80000
 34c:	800027b7          	lui	a5,0x80002
 350:	00bec8b7          	lui	a7,0xbec
 354:	00430313          	addi	t1,t1,4 # 80000004 <__stack_top+0x5ffff004>
 358:	00478793          	addi	a5,a5,4 # 80002004 <__stack_top+0x60001004>
 35c:	c2088893          	addi	a7,a7,-992 # bebc20 <__data_load_start+0xbeb2e0>
 360:	00500e93          	li	t4,5
 364:	80002737          	lui	a4,0x80002
 368:	00a00e13          	li	t3,10
 36c:	01d32023          	sw	t4,0(t1)
 370:	0007a603          	lw	a2,0(a5)
 374:	00072683          	lw	a3,0(a4) # 80002000 <__stack_top+0x60001000>
 378:	0007a583          	lw	a1,0(a5)
 37c:	feb61ae3          	bne	a2,a1,370 <main+0x2cc>
 380:	01168833          	add	a6,a3,a7
 384:	00d836b3          	sltu	a3,a6,a3
 388:	00c68533          	add	a0,a3,a2
 38c:	0007a683          	lw	a3,0(a5)
 390:	00072583          	lw	a1,0(a4)
 394:	0007a603          	lw	a2,0(a5)
 398:	fec69ae3          	bne	a3,a2,38c <main+0x2e8>
 39c:	fea6e8e3          	bltu	a3,a0,38c <main+0x2e8>
 3a0:	00d51463          	bne	a0,a3,3a8 <main+0x304>
 3a4:	ff05e4e3          	bltu	a1,a6,38c <main+0x2e8>
 3a8:	01c32023          	sw	t3,0(t1)
 3ac:	0007a603          	lw	a2,0(a5)
 3b0:	00072683          	lw	a3,0(a4)
 3b4:	0007a583          	lw	a1,0(a5)
 3b8:	feb61ae3          	bne	a2,a1,3ac <main+0x308>
 3bc:	01168833          	add	a6,a3,a7
 3c0:	00d836b3          	sltu	a3,a6,a3
 3c4:	00c68533          	add	a0,a3,a2
 3c8:	0007a683          	lw	a3,0(a5)
 3cc:	00072583          	lw	a1,0(a4)
 3d0:	0007a603          	lw	a2,0(a5)
 3d4:	fec69ae3          	bne	a3,a2,3c8 <main+0x324>
 3d8:	fea6e8e3          	bltu	a3,a0,3c8 <main+0x324>
 3dc:	f8d518e3          	bne	a0,a3,36c <main+0x2c8>
 3e0:	ff05e4e3          	bltu	a1,a6,3c8 <main+0x324>
 3e4:	f89ff06f          	j	36c <main+0x2c8>
 3e8:	91cc8513          	addi	a0,s9,-1764 # 91c <npu_matmul_4x4+0x1ec>
 3ec:	c75ff0ef          	jal	60 <uart_print_str>
 3f0:	f35ff06f          	j	324 <main+0x280>
 3f4:	00001537          	lui	a0,0x1
 3f8:	92450513          	addi	a0,a0,-1756 # 924 <npu_matmul_4x4+0x1f4>
 3fc:	c65ff0ef          	jal	60 <uart_print_str>
 400:	f49ff06f          	j	348 <main+0x2a4>

00000404 <uart_putc>:
 404:	80001737          	lui	a4,0x80001
 408:	00870713          	addi	a4,a4,8 # 80001008 <__stack_top+0x60000008>
 40c:	800016b7          	lui	a3,0x80001
 410:	00072783          	lw	a5,0(a4)
 414:	0087f793          	andi	a5,a5,8
 418:	fe079ce3          	bnez	a5,410 <uart_putc+0xc>
 41c:	00a6a023          	sw	a0,0(a3) # 80001000 <__stack_top+0x60000000>
 420:	00008067          	ret

00000424 <uart_puts>:
 424:	00054683          	lbu	a3,0(a0)
 428:	02068663          	beqz	a3,454 <uart_puts+0x30>
 42c:	80001737          	lui	a4,0x80001
 430:	00870713          	addi	a4,a4,8 # 80001008 <__stack_top+0x60000008>
 434:	80001637          	lui	a2,0x80001
 438:	00150513          	addi	a0,a0,1
 43c:	00072783          	lw	a5,0(a4)
 440:	0087f793          	andi	a5,a5,8
 444:	fe079ce3          	bnez	a5,43c <uart_puts+0x18>
 448:	00d62023          	sw	a3,0(a2) # 80001000 <__stack_top+0x60000000>
 44c:	00054683          	lbu	a3,0(a0)
 450:	fe0694e3          	bnez	a3,438 <uart_puts+0x14>
 454:	00008067          	ret

00000458 <uart_put_hex32>:
 458:	80001737          	lui	a4,0x80001
 45c:	00870713          	addi	a4,a4,8 # 80001008 <__stack_top+0x60000008>
 460:	800016b7          	lui	a3,0x80001
 464:	00072783          	lw	a5,0(a4)
 468:	0087f793          	andi	a5,a5,8
 46c:	fe079ce3          	bnez	a5,464 <uart_put_hex32+0xc>
 470:	03000793          	li	a5,48
 474:	80001737          	lui	a4,0x80001
 478:	00f6a023          	sw	a5,0(a3) # 80001000 <__stack_top+0x60000000>
 47c:	00870713          	addi	a4,a4,8 # 80001008 <__stack_top+0x60000008>
 480:	800016b7          	lui	a3,0x80001
 484:	00072783          	lw	a5,0(a4)
 488:	0087f793          	andi	a5,a5,8
 48c:	fe079ce3          	bnez	a5,484 <uart_put_hex32+0x2c>
 490:	07800793          	li	a5,120
 494:	80001737          	lui	a4,0x80001
 498:	00f6a023          	sw	a5,0(a3) # 80001000 <__stack_top+0x60000000>
 49c:	00870713          	addi	a4,a4,8 # 80001008 <__stack_top+0x60000008>
 4a0:	01c00693          	li	a3,28
 4a4:	00900893          	li	a7,9
 4a8:	80001837          	lui	a6,0x80001
 4ac:	ffc00593          	li	a1,-4
 4b0:	00d557b3          	srl	a5,a0,a3
 4b4:	00f7f793          	andi	a5,a5,15
 4b8:	03778613          	addi	a2,a5,55
 4bc:	00f8e463          	bltu	a7,a5,4c4 <uart_put_hex32+0x6c>
 4c0:	03078613          	addi	a2,a5,48
 4c4:	00072783          	lw	a5,0(a4)
 4c8:	0087f793          	andi	a5,a5,8
 4cc:	fe079ce3          	bnez	a5,4c4 <uart_put_hex32+0x6c>
 4d0:	00c82023          	sw	a2,0(a6) # 80001000 <__stack_top+0x60000000>
 4d4:	ffc68693          	addi	a3,a3,-4
 4d8:	fcb69ce3          	bne	a3,a1,4b0 <uart_put_hex32+0x58>
 4dc:	00008067          	ret

000004e0 <uart_put_dec>:
 4e0:	0c054663          	bltz	a0,5ac <uart_put_dec+0xcc>
 4e4:	80001737          	lui	a4,0x80001
 4e8:	00870713          	addi	a4,a4,8 # 80001008 <__stack_top+0x60000008>
 4ec:	800016b7          	lui	a3,0x80001
 4f0:	00051e63          	bnez	a0,50c <uart_put_dec+0x2c>
 4f4:	00072783          	lw	a5,0(a4)
 4f8:	0087f793          	andi	a5,a5,8
 4fc:	fe079ce3          	bnez	a5,4f4 <uart_put_dec+0x14>
 500:	03000793          	li	a5,48
 504:	00f6a023          	sw	a5,0(a3) # 80001000 <__stack_top+0x60000000>
 508:	00008067          	ret
 50c:	00000893          	li	a7,0
 510:	ff010113          	addi	sp,sp,-16
 514:	ccccd837          	lui	a6,0xccccd
 518:	ccd80813          	addi	a6,a6,-819 # cccccccd <__stack_top+0xacccbccd>
 51c:	00000693          	li	a3,0
 520:	00410613          	addi	a2,sp,4
 524:	030537b3          	mulhu	a5,a0,a6
 528:	00168693          	addi	a3,a3,1
 52c:	00d605b3          	add	a1,a2,a3
 530:	0037d793          	srli	a5,a5,0x3
 534:	00279713          	slli	a4,a5,0x2
 538:	00f70733          	add	a4,a4,a5
 53c:	00171713          	slli	a4,a4,0x1
 540:	40e50533          	sub	a0,a0,a4
 544:	03050713          	addi	a4,a0,48
 548:	fee58fa3          	sb	a4,-1(a1)
 54c:	00078513          	mv	a0,a5
 550:	fc079ae3          	bnez	a5,524 <uart_put_dec+0x44>
 554:	02088263          	beqz	a7,578 <uart_put_dec+0x98>
 558:	80001737          	lui	a4,0x80001
 55c:	00870713          	addi	a4,a4,8 # 80001008 <__stack_top+0x60000008>
 560:	800015b7          	lui	a1,0x80001
 564:	00072783          	lw	a5,0(a4)
 568:	0087f793          	andi	a5,a5,8
 56c:	fe079ce3          	bnez	a5,564 <uart_put_dec+0x84>
 570:	02d00793          	li	a5,45
 574:	00f5a023          	sw	a5,0(a1) # 80001000 <__stack_top+0x60000000>
 578:	80001737          	lui	a4,0x80001
 57c:	00d606b3          	add	a3,a2,a3
 580:	00870713          	addi	a4,a4,8 # 80001008 <__stack_top+0x60000008>
 584:	80001537          	lui	a0,0x80001
 588:	fff6c583          	lbu	a1,-1(a3)
 58c:	00072783          	lw	a5,0(a4)
 590:	0087f793          	andi	a5,a5,8
 594:	fe079ce3          	bnez	a5,58c <uart_put_dec+0xac>
 598:	00b52023          	sw	a1,0(a0) # 80001000 <__stack_top+0x60000000>
 59c:	fff68693          	addi	a3,a3,-1
 5a0:	fed614e3          	bne	a2,a3,588 <uart_put_dec+0xa8>
 5a4:	01010113          	addi	sp,sp,16
 5a8:	00008067          	ret
 5ac:	40a00533          	neg	a0,a0
 5b0:	00100893          	li	a7,1
 5b4:	f5dff06f          	j	510 <uart_put_dec+0x30>

000005b8 <uart_newline>:
 5b8:	80001737          	lui	a4,0x80001
 5bc:	00870713          	addi	a4,a4,8 # 80001008 <__stack_top+0x60000008>
 5c0:	800016b7          	lui	a3,0x80001
 5c4:	00072783          	lw	a5,0(a4)
 5c8:	0087f793          	andi	a5,a5,8
 5cc:	fe079ce3          	bnez	a5,5c4 <uart_newline+0xc>
 5d0:	00d00793          	li	a5,13
 5d4:	80001737          	lui	a4,0x80001
 5d8:	00f6a023          	sw	a5,0(a3) # 80001000 <__stack_top+0x60000000>
 5dc:	00870713          	addi	a4,a4,8 # 80001008 <__stack_top+0x60000008>
 5e0:	800016b7          	lui	a3,0x80001
 5e4:	00072783          	lw	a5,0(a4)
 5e8:	0087f793          	andi	a5,a5,8
 5ec:	fe079ce3          	bnez	a5,5e4 <uart_newline+0x2c>
 5f0:	00a00793          	li	a5,10
 5f4:	00f6a023          	sw	a5,0(a3) # 80001000 <__stack_top+0x60000000>
 5f8:	00008067          	ret

000005fc <uart_rx_ready>:
 5fc:	800017b7          	lui	a5,0x80001
 600:	0087a503          	lw	a0,8(a5) # 80001008 <__stack_top+0x60000008>
 604:	00155513          	srli	a0,a0,0x1
 608:	00157513          	andi	a0,a0,1
 60c:	00008067          	ret

00000610 <uart_getc>:
 610:	80001737          	lui	a4,0x80001
 614:	00870713          	addi	a4,a4,8 # 80001008 <__stack_top+0x60000008>
 618:	00072783          	lw	a5,0(a4)
 61c:	0027f793          	andi	a5,a5,2
 620:	fe078ce3          	beqz	a5,618 <uart_getc+0x8>
 624:	800017b7          	lui	a5,0x80001
 628:	0047a503          	lw	a0,4(a5) # 80001004 <__stack_top+0x60000004>
 62c:	0ff57513          	zext.b	a0,a0
 630:	00008067          	ret

00000634 <npu_load_weight_row>:
 634:	0ff77713          	zext.b	a4,a4
 638:	01071713          	slli	a4,a4,0x10
 63c:	0ff6f693          	zext.b	a3,a3
 640:	01879793          	slli	a5,a5,0x18
 644:	00e7e7b3          	or	a5,a5,a4
 648:	00869693          	slli	a3,a3,0x8
 64c:	00259593          	slli	a1,a1,0x2
 650:	80003737          	lui	a4,0x80003
 654:	00d7e7b3          	or	a5,a5,a3
 658:	00a51513          	slli	a0,a0,0xa
 65c:	0ff67613          	zext.b	a2,a2
 660:	00e585b3          	add	a1,a1,a4
 664:	00c7e7b3          	or	a5,a5,a2
 668:	00a585b3          	add	a1,a1,a0
 66c:	00f5a023          	sw	a5,0(a1)
 670:	00008067          	ret

00000674 <npu_set_activations>:
 674:	0ff6f693          	zext.b	a3,a3
 678:	01069693          	slli	a3,a3,0x10
 67c:	0ff67613          	zext.b	a2,a2
 680:	01871713          	slli	a4,a4,0x18
 684:	00861613          	slli	a2,a2,0x8
 688:	00d76733          	or	a4,a4,a3
 68c:	800037b7          	lui	a5,0x80003
 690:	00c76733          	or	a4,a4,a2
 694:	00a51513          	slli	a0,a0,0xa
 698:	0ff5f593          	zext.b	a1,a1
 69c:	01078793          	addi	a5,a5,16 # 80003010 <__stack_top+0x60002010>
 6a0:	00b76733          	or	a4,a4,a1
 6a4:	00f50533          	add	a0,a0,a5
 6a8:	00e52023          	sw	a4,0(a0)
 6ac:	00008067          	ret

000006b0 <npu_set_bias>:
 6b0:	800037b7          	lui	a5,0x80003
 6b4:	00259593          	slli	a1,a1,0x2
 6b8:	01478793          	addi	a5,a5,20 # 80003014 <__stack_top+0x60002014>
 6bc:	00a51513          	slli	a0,a0,0xa
 6c0:	00f585b3          	add	a1,a1,a5
 6c4:	00a585b3          	add	a1,a1,a0
 6c8:	00c5a023          	sw	a2,0(a1)
 6cc:	00008067          	ret

000006d0 <npu_launch>:
 6d0:	00a03533          	snez	a0,a0
 6d4:	00151513          	slli	a0,a0,0x1
 6d8:	00150513          	addi	a0,a0,1
 6dc:	00058463          	beqz	a1,6e4 <npu_launch+0x14>
 6e0:	00456513          	ori	a0,a0,4
 6e4:	00060463          	beqz	a2,6ec <npu_launch+0x1c>
 6e8:	00856513          	ori	a0,a0,8
 6ec:	800047b7          	lui	a5,0x80004
 6f0:	80a7a023          	sw	a0,-2048(a5) # 80003800 <__stack_top+0x60002800>
 6f4:	00008067          	ret

000006f8 <npu_wait_done>:
 6f8:	80004737          	lui	a4,0x80004
 6fc:	80470713          	addi	a4,a4,-2044 # 80003804 <__stack_top+0x60002804>
 700:	00072783          	lw	a5,0(a4)
 704:	0017f793          	andi	a5,a5,1
 708:	fe079ce3          	bnez	a5,700 <npu_wait_done+0x8>
 70c:	00008067          	ret

00000710 <npu_read_result>:
 710:	800037b7          	lui	a5,0x80003
 714:	02478793          	addi	a5,a5,36 # 80003024 <__stack_top+0x60002024>
 718:	00259593          	slli	a1,a1,0x2
 71c:	00a51513          	slli	a0,a0,0xa
 720:	00f585b3          	add	a1,a1,a5
 724:	00a585b3          	add	a1,a1,a0
 728:	0005a503          	lw	a0,0(a1)
 72c:	00008067          	ret

00000730 <npu_matmul_4x4>:
 730:	00154683          	lbu	a3,1(a0)
 734:	00054803          	lbu	a6,0(a0)
 738:	00254703          	lbu	a4,2(a0)
 73c:	00354783          	lbu	a5,3(a0)
 740:	00869693          	slli	a3,a3,0x8
 744:	0106e6b3          	or	a3,a3,a6
 748:	01071713          	slli	a4,a4,0x10
 74c:	00d76733          	or	a4,a4,a3
 750:	01879793          	slli	a5,a5,0x18
 754:	00e7e7b3          	or	a5,a5,a4
 758:	80003737          	lui	a4,0x80003
 75c:	00f72023          	sw	a5,0(a4) # 80003000 <__stack_top+0x60002000>
 760:	00554683          	lbu	a3,5(a0)
 764:	00454803          	lbu	a6,4(a0)
 768:	00654703          	lbu	a4,6(a0)
 76c:	00754783          	lbu	a5,7(a0)
 770:	00869693          	slli	a3,a3,0x8
 774:	0106e6b3          	or	a3,a3,a6
 778:	01071713          	slli	a4,a4,0x10
 77c:	00d76733          	or	a4,a4,a3
 780:	01879793          	slli	a5,a5,0x18
 784:	00e7e7b3          	or	a5,a5,a4
 788:	800036b7          	lui	a3,0x80003
 78c:	00f6a223          	sw	a5,4(a3) # 80003004 <__stack_top+0x60002004>
 790:	00954683          	lbu	a3,9(a0)
 794:	00854803          	lbu	a6,8(a0)
 798:	00a54703          	lbu	a4,10(a0)
 79c:	00b54783          	lbu	a5,11(a0)
 7a0:	00869693          	slli	a3,a3,0x8
 7a4:	0106e6b3          	or	a3,a3,a6
 7a8:	01071713          	slli	a4,a4,0x10
 7ac:	00d76733          	or	a4,a4,a3
 7b0:	01879793          	slli	a5,a5,0x18
 7b4:	00e7e7b3          	or	a5,a5,a4
 7b8:	800036b7          	lui	a3,0x80003
 7bc:	00f6a423          	sw	a5,8(a3) # 80003008 <__stack_top+0x60002008>
 7c0:	00d54683          	lbu	a3,13(a0)
 7c4:	00c54803          	lbu	a6,12(a0)
 7c8:	00e54703          	lbu	a4,14(a0)
 7cc:	00f54783          	lbu	a5,15(a0)
 7d0:	00869693          	slli	a3,a3,0x8
 7d4:	0106e6b3          	or	a3,a3,a6
 7d8:	01071713          	slli	a4,a4,0x10
 7dc:	00d76733          	or	a4,a4,a3
 7e0:	01879793          	slli	a5,a5,0x18
 7e4:	00e7e7b3          	or	a5,a5,a4
 7e8:	800036b7          	lui	a3,0x80003
 7ec:	00f6a623          	sw	a5,12(a3) # 8000300c <__stack_top+0x6000200c>
 7f0:	0015c683          	lbu	a3,1(a1)
 7f4:	0005c503          	lbu	a0,0(a1)
 7f8:	0025c703          	lbu	a4,2(a1)
 7fc:	0035c783          	lbu	a5,3(a1)
 800:	00869693          	slli	a3,a3,0x8
 804:	00a6e6b3          	or	a3,a3,a0
 808:	01071713          	slli	a4,a4,0x10
 80c:	00d76733          	or	a4,a4,a3
 810:	01879793          	slli	a5,a5,0x18
 814:	800036b7          	lui	a3,0x80003
 818:	00e7e7b3          	or	a5,a5,a4
 81c:	00f6a823          	sw	a5,16(a3) # 80003010 <__stack_top+0x60002010>
 820:	0006aa23          	sw	zero,20(a3)
 824:	0006ac23          	sw	zero,24(a3)
 828:	0006ae23          	sw	zero,28(a3)
 82c:	0206a023          	sw	zero,32(a3)
 830:	800047b7          	lui	a5,0x80004
 834:	00100693          	li	a3,1
 838:	80d7a023          	sw	a3,-2048(a5) # 80003800 <__stack_top+0x60002800>
 83c:	80478713          	addi	a4,a5,-2044
 840:	00072783          	lw	a5,0(a4)
 844:	0017f793          	andi	a5,a5,1
 848:	fe079ce3          	bnez	a5,840 <npu_matmul_4x4+0x110>
 84c:	800037b7          	lui	a5,0x80003
 850:	0247a703          	lw	a4,36(a5) # 80003024 <__stack_top+0x60002024>
 854:	800037b7          	lui	a5,0x80003
 858:	00e62023          	sw	a4,0(a2)
 85c:	0287a703          	lw	a4,40(a5) # 80003028 <__stack_top+0x60002028>
 860:	800037b7          	lui	a5,0x80003
 864:	00e62223          	sw	a4,4(a2)
 868:	02c7a703          	lw	a4,44(a5) # 8000302c <__stack_top+0x6000202c>
 86c:	800037b7          	lui	a5,0x80003
 870:	03078793          	addi	a5,a5,48 # 80003030 <__stack_top+0x60002030>
 874:	00e62423          	sw	a4,8(a2)
 878:	0007a783          	lw	a5,0(a5)
 87c:	00f62623          	sw	a5,12(a2)
 880:	00008067          	ret
 884:	5b20                	.insn	2, 0x5b20
 886:	4146                	.insn	2, 0x4146
 888:	4c49                	.insn	2, 0x4c49
 88a:	005d                	.insn	2, 0x005d
 88c:	3d3d                	.insn	2, 0x3d3d
 88e:	3d3d                	.insn	2, 0x3d3d
 890:	3d3d                	.insn	2, 0x3d3d
 892:	3d3d                	.insn	2, 0x3d3d
 894:	3d3d                	.insn	2, 0x3d3d
 896:	3d3d                	.insn	2, 0x3d3d
 898:	3d3d                	.insn	2, 0x3d3d
 89a:	3d3d                	.insn	2, 0x3d3d
 89c:	3d3d                	.insn	2, 0x3d3d
 89e:	3d3d                	.insn	2, 0x3d3d
 8a0:	3d3d                	.insn	2, 0x3d3d
 8a2:	3d3d                	.insn	2, 0x3d3d
 8a4:	3d3d                	.insn	2, 0x3d3d
 8a6:	3d3d                	.insn	2, 0x3d3d
 8a8:	3d3d                	.insn	2, 0x3d3d
 8aa:	3d3d                	.insn	2, 0x3d3d
 8ac:	0000                	.insn	2, 0x0000
 8ae:	0000                	.insn	2, 0x0000
 8b0:	4f4f425b          	.insn	4, 0x4f4f425b
 8b4:	5d54                	.insn	2, 0x5d54
 8b6:	5020                	.insn	2, 0x5020
 8b8:	7069                	.insn	2, 0x7069
 8ba:	6c65                	.insn	2, 0x6c65
 8bc:	6e69                	.insn	2, 0x6e69
 8be:	2065                	.insn	2, 0x2065
 8c0:	5652                	.insn	2, 0x5652
 8c2:	4d493233          	.insn	4, 0x4d493233
 8c6:	5320                	.insn	2, 0x5320
 8c8:	7620436f          	jal	t1,502a <__data_load_start+0x46ea>
 8cc:	2e32                	.insn	2, 0x2e32
 8ce:	0030                	.insn	2, 0x0030
 8d0:	4950475b          	.insn	4, 0x4950475b
 8d4:	4c205d4f          	.insn	4, 0x4c205d4f
 8d8:	4445                	.insn	2, 0x4445
 8da:	7320                	.insn	2, 0x7320
 8dc:	206e6163          	bltu	t3,t1,ade <__data_load_start+0x19e>
 8e0:	00004b4f          	.insn	4, 0x4b4f
 8e4:	4958415b          	.insn	4, 0x4958415b
 8e8:	5d34                	.insn	2, 0x5d34
 8ea:	4220                	.insn	2, 0x4220
 8ec:	7375                	.insn	2, 0x7375
 8ee:	7420                	.insn	2, 0x7420
 8f0:	7365                	.insn	2, 0x7365
 8f2:	2074                	.insn	2, 0x2074
 8f4:	00004b4f          	.insn	4, 0x4b4f
 8f8:	55504e5b          	.insn	4, 0x55504e5b
 8fc:	205d                	.insn	2, 0x205d
 8fe:	614d                	.insn	2, 0x614d
 900:	7274                	.insn	2, 0x7274
 902:	7869                	.insn	2, 0x7869
 904:	3420                	.insn	2, 0x3420
 906:	3478                	.insn	2, 0x3478
 908:	5020                	.insn	2, 0x5020
 90a:	6e69                	.insn	2, 0x6e69
 90c:	6f502d67          	.insn	4, 0x6f502d67
 910:	676e                	.insn	2, 0x676e
 912:	4420                	.insn	2, 0x4420
 914:	6d65                	.insn	2, 0x6d65
 916:	2e2e2e6f          	jal	t3,e2bf8 <__data_load_start+0xe22b8>
 91a:	0000                	.insn	2, 0x0000
 91c:	5b20                	.insn	2, 0x5b20
 91e:	005d4b4f          	.insn	4, 0x005d4b4f
 922:	0000                	.insn	2, 0x0000
 924:	5345525b          	.insn	4, 0x5345525b
 928:	4c55                	.insn	2, 0x4c55
 92a:	5d54                	.insn	2, 0x5d54
 92c:	4120                	.insn	2, 0x4120
 92e:	4c4c                	.insn	2, 0x4c4c
 930:	5420                	.insn	2, 0x5420
 932:	5345                	.insn	2, 0x5345
 934:	5354                	.insn	2, 0x5354
 936:	5020                	.insn	2, 0x5020
 938:	5341                	.insn	2, 0x5341
 93a:	00444553          	.insn	4, 0x00444553
	...
