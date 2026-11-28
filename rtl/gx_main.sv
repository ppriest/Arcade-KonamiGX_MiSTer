// SPDX-License-Identifier: GPL-3.0-or-later
//
// Konami GX type 2 main board: the 68EC020 (TG68K.C), MAME's gx_type2_map,
// work RAM, palette, the video (gx_video), the ESC (gx_esc), the EEPROM, the
// I/O ports and the interrupt logic. The sound side is a port: the K056800
// mailbox, which the bench answers until the sound CPU exists (Phase 3).
//
// Reference for everything here is konamigx.cpp; each block names the MAME
// function it follows.
//
// ---- CPU and bus
// TG68KdotC_Kernel directly, with the generics and the ready handshake the
// Phase 0 bench proved against MAME's boot trace (sim/gx_boot_tb): a level
// `ready`, held until the kernel takes the access on a clock-enabled cycle.
// The kernel runs on its own clk_cpu, 24 MHz, since Phase 0 measured its
// standalone Fmax at 49 MHz (docs/ROADMAP.md). clk_cpu is clk / 2 from the
// same PLL at phase 0, so every clk_cpu edge is a clk edge and the paths
// between the two are timed like any other. What the unit needs to know is
// which clk cycles end at a kernel edge: cpu_cen, from a toggle in the
// kernel's domain seen in this one. The benches drive clk_cpu as a second
// clock with coincident edges.
//
// The ROM is behind gx_romcache, the 68EC020's instruction cache sized up:
// a hit is one wait state, the bench's ROM model; the external port is a
// granule of the packed SDRAM image (rtl/memory/gx_sdram_top.sv).
//
// One access unit serves two masters: the CPU, and the ESC while the CPU's
// write that started it is held unacknowledged. Every internal RAM is a
// registered-read gx_sdpram or jtframe RAM: data a clock after the address
// (VRAM: two). The ROM is external, req/ok.
//
// An interrupt acknowledge (FC = 111) is answered at once; TG68K auto-
// vectors (IPL_autovector = 1) but still runs the cycle, at 0xFFFFFFF0 |
// level << 1, which is how HOLD_LINE-style interrupts are cleared here.
//
// ---- interrupts (konamigx.cpp)
//   level 1  vblank: raised at the K053252's INT1 edge if wrport1_1 has
//            0x81 then (or syncen bit 0), and held until the acknowledge
//            cycle or the game's acknowledge through K053252 register 0x0e
//            (MAME: HOLD_LINE, vblank_irq_ack_w's CLEAR_LINE). INT1 rises
//            only after that acknowledge, which is MAME's syncen bit 5.
//            An INT1 that came while the level was disabled is not
//            delivered when it is enabled: it was, once, and Crazy Cross
//            took the interrupt between enabling it (91) and enabling the
//            object DMA's (95); the handler wrote back 90, IRQ 3 never came,
//            and the game stopped with a black screen.
//            syncen bit 0, set by any write of wrport1_1 with bit 7 and bit
//            0, lets the next INT1 through once even if bit 0 has been
//            cleared since: tbyahhoo writes 91, d1, then 90 and waits for
//            the vblank handler, which writes 91 back. Not while bit 7 is
//            clear (MAME's does; see the INT edge below).
//   level 2  the K053252's INT2, gated by 0x82 (ack: register 0x0f), with
//            syncen bit 1 as bit 0 for level 1.
//   level 3  object DMA end: MAME's dmastart/dmaend -- at vblank start the
//            DMA busy bit (rdport1_3 bit 1) rises; 384 us later (288 us at
//            8 MHz dots) it falls and, if wrport1_1 has 0x84 or syncen bit 2,
//            IRQ 3 is raised and rdport1_3 bit 7 cleared. Held until
//            acknowledged, as HOLD_LINE.
//   level 4  ESC done, if wrport1_1 bit 4: rdport1_3 bit 3 cleared, held
//            until acknowledged.
//
// ---- not here yet: the K056832/K055673 ROM readback windows (0xd00000,
// 0xd4a000), control_w's reset lines, the watchdog, coin counters.

// The Type 3/4 and Type 1 bitstreams have no 056734 and no x byte in the
// palette RAM
`ifdef GX_T34
`define GX_NO_K734
`endif
`ifdef GX_T1
`define GX_NO_K734
`endif

module gx_main (
    input             rst,
    input             clk,                  // 48 MHz
    input             clk_cpu,              // 24 MHz, clk / 2, phase 0

    // program/data ROM, 0x000000-0x7fffff, one word per request
    output            rom_cs,               // a granule of the packed image (gx_romcache)
    output     [19:0] rom_addr,
    input             rom_ok,
    input      [63:0] rom_data,

    // graphics ROMs
    output     [23:0] tile_rom_addr,
    output            tile_rom_cs,
    input             tile_rom_ok,
    input      [63:0] tile_rom_data,     // the row's bytes, byte 0 in [63:56]
    output     [23:0] tile_rom2_addr,    // the Type 3/4 build's second tile client
    output            tile_rom2_cs,
    input             tile_rom2_ok,
    input      [63:0] tile_rom2_data,
    output     [22:0] obj_rom_addr,
    output            obj_rom_cs,
    output     [22:0] obj_pf_addr,           // the row the sprite scan will draw next
    output            obj_pf_cs,
    input             obj_rom_ok,
    input      [63:0] obj_rom_data,      // the half-row's bytes, byte 0 in [63:56]

    // K056800 mailbox (0xd52000, register n = byte 2n): the bench answers
    output reg        snd_wr,
    output reg        snd_rd,
    output reg [ 3:0] snd_addr,
    output reg [ 7:0] snd_dout,
    input      [ 7:0] snd_din,               // valid the clock after snd_rd

    // board inputs, active low as MAME's ports
    input      [31:0] inputs,               // 0xd5c000: P1 31-24 .. P4 7-0
    input      [ 7:0] coins,                // 0xd5a002: coins/services
    input      [15:0] dsw,                  // 0xd5a000: DSW1, DSW2
    input      [ 7:0] service,              // 0xd5e000 bits 31-24

    // EEPROM image load
    input             ee_blank,             // sweep the 93C46 to all ones (gx_eeprom93c46)
    input             ee_load_we,
    input      [ 5:0] ee_load_addr,
    input      [15:0] ee_load_data,
    input      [ 5:0] ee_rd_addr,           // the NVRAM save reads the 93C46 back
    output     [15:0] ee_rd_data,
    output            ee_written,           // the game changed it (a save is due)

    // per-game K056832 layer offsets
    input  signed [7:0] offs_x [4],
    input  signed [7:0] offs_y [4],
    input      [ 3:0] primode,              // konamigx_mixer_primode for the set
    input      [ 1:0] tile_bpp,             // K056832 depth: 0 5 bpp, 1 6 bpp, 2 8 bpp
    input      [ 1:0] obj_layout,           // K055673 layout: 0 GX, 1 RNG, 2 GX6, 3 LE2
    input      [ 1:0] obj_pri_raw,          // 1 dragoonj's, 2 salmndr2's sprite priority callback
    input      [ 9:0] vis_x0,               // the visible window (gx_board_cfg)
    input      [9:0] vis_w,
    input      [ 9:0] obj_hadj,             // the set's K055673 dx - (-26), signed
    input             esc_gen,              // the set's ESC callback generates sprites
    input      [23:0] esc_src,              // from this list
    input      [ 8:0] esc_count,            // of this many entries
    input             esc_copy,             // the callback copies the list (konamigx_esc_alert mode 0)
    input             esc_sal2,             // ... builds it from the object records (mode 1)
    input             prot4,                // 0xcc0000-0xcc0007 is the type 4 Xilinx protection, not the ESC
    input             fj_dma,               // 0xdb0000-0xdb001f is fantjour's DMA (gameDefs special 9)
    input             esc_chip,             // the set has the 056734: run it (rtl/esc/k056734.sv), not gx_esc's C
    input      [15:0] esc_s10,              // its constants (gx_board_cfg, docs/ESC.md)
    input      [ 3:0] esc_s11n,
    input      [31:0] esc_xor,
    input      [63:0] esc_lanes,
    input             t34,                  // a Type 3/4 set (gx_board_cfg; the KonamiGXT34 bitstream, docs/TYPE34.md)
    input             t4_cfg,               // a Type 4 set (gx_board_cfg, clk_sys)
    input      [ 2:0] ps_oy_cfg,            // its K053936 row offset, [2] map wrap
    input             t1_cfg,               // a Type 1 set (gx_board_cfg, clk_sys; the KonamiGXT1 bitstream, docs/TYPE1.md)
    input             t1g_cfg,              // a Type 1 golf set (gx_board_cfg, clk_sys)
    input      [ 4:0] vis_y0,               // the visible window's first bitmap row
    input      [ 9:0] obj_vadj,             // -23 less the set's K055673 dy, signed (gx_board_cfg)
    input      [ 7:0] an_steer,             // Type 1: the ADC0834's channel 0 (steering)
    input      [ 7:0] an_gas,               // and channel 1 (gas pedal)
    // Type 1: the K053936's map RAM (0xec0000, 128 KB) in SDRAM: reads a
    // granule through t1m_, writes a byte or word through t1w_ (t1w_addr the
    // byte offset), the read port's granules dropped after each write
    output reg        t1m_cs,
    output reg [13:0] t1m_addr,
    input             t1m_ok,
    input      [63:0] t1m_data,
    output reg        t1m_inval,
    output reg        t1w_req,
    output reg [16:0] t1w_addr,
    output reg [15:0] t1w_data,
    output reg        t1w_we16,
    input             t1w_busy,
    input      [ 4:0] rom_uncached,         // clocks an instruction fetch takes while CACR's cache is off
    input             tile_rb66,            // the K056832 window is k_6bpp_rom_long_r (six-byte rows)
    input             guns,                 // le2: the light guns at 0xd44000, P2's trigger at 0xd5e002
    input      [31:0] gun_h,                // le2_gun_H_r
    input      [31:0] gun_v,                // le2_gun_V_r
    input             gun_trig2,            // player 2's trigger
    input             orient_fy,            // ORIENTATION_FLIP_Y sets (gx_video)

    // video out
    output     [23:0] rgb,
    output            vid_lhbl, vid_lvbl, vid_hs, vid_vs,
    output            vid_sub,              // Type 3/4: this frame is the sub monitor's (gx_t34_fb)
    // Type 3/4: the K053936's SDRAM clients (gx_psac, through gx_video)
    output            psm_cs,
    output     [15:0] psm_addr,
    input             psm_ok,
    input      [63:0] psm_data,
    output     [ 3:0] pst_cs,
    output     [71:0] pst_addr,
    input      [ 3:0] pst_ok,
    input     [255:0] pst_data,
    // Type 1's terrain frame store (gx_t1_psac4): DDR3
    input             t1_ddr_busy,
    output     [ 7:0] t1_ddr_burstcnt,
    output     [28:0] t1_ddr_addr,
    output     [63:0] t1_ddr_din,
    output     [ 7:0] t1_ddr_be,
    output            t1_ddr_we,
    output            t1_ddr_rd,
    input      [63:0] t1_ddr_dout,
    input             t1_ddr_dout_ready,
    output    [159:0] t1_dbg,
    input      [  7:0] t1_ctl,              // the terrain's debug control (gx_t1_psac4 ctl)
    output            pxl_cen_o,            // the dot clock enable, for the video output
    output     [ 3:0] pxl_div_o,            // clk a pixel: 8, 6, 4 or 3 (CRT Adjust)
    output            unsupported,

    // observation for the bench
    output     [23:0] dbg_addr,
    output            dbg_access,           // one clock per completed CPU access
    output            dbg_we,
    output     [ 1:0] dbg_be,
    output     [15:0] dbg_data,
    output     [63:0] dbg_ee,               // the 93C46's state (gx_eeprom93c46 dbg)
    output     [15:0] dbg_rom_hits,
    output     [15:0] dbg_rom_misses,
    output     [63:0] dbg_irq,               // interrupt acks per level, the enable byte, the lines
    output     [ 1:0] dbg_esc,               // { the CPU is held on its ESC write, the ESC is busy }
    output     [95:0] dbg_esc_st,            // { count2, SR high byte, ESC completions, gx_esc dbg[63:0] }
    output     [95:0] dbg_obj,               // sprite DMA starts, vblanks, OBJSET1, short lines (probe J)
    output reg [63:0] dbg_k338,              // the last write to K054338 register 14's high byte (probe O)
    output    [135:0] dbg_shd,               // gx_obj's shadow-code-1 tile probe (probe O)
    output    [111:0] dbg_mix,               // the mixer's registers (probe L)
    output    [203:0] dbg_line,              // line time, tilemap, sprites, K053936 (probe T)
    input             tm_blank_skip,         // gx_tilemap's blank-row skip on
    input             spr_mix_on,            // gx_mixer: a sprite's effect bits are its mix code (OSD)
    output     [83:0] dbg_rom,               // the last granule the CPU cache fetched (probe M)
    input             peek_t,                // JTAG: read one granule of the packed image
    input      [19:0] peek_addr,
    // JTAG: read four words of anything the CPU can read (scripts/memdump.py)
    input             pause_cpu,           // hold the 68020 where it is (the Pause button)
    output            snd_run,             // control_w bit 22: the sound CPU runs
    input      [25:0] rom_top,             // SDRAM bytes the packed CPU image occupies
    // the graphics regions, and the port the ROM readback windows read them
    // back through
    input      [25:0] tile_base,
    input      [25:0] obj_base,
    input      [26:0] psac_base,         // Type 1: gfx3 (the K053936's CROM)
    output reg        gfx_cs,
    output reg [23:0] gfx_addr,          // granule: 27-bit byte addresses (Rushing Heroes' sprites reach 75 MB)
    input             gfx_ok,
    input      [63:0] gfx_data,
    input             mem_t,
    input      [23:1] mem_addr,
    output     [87:0] dbg_mem,               // { addr, done, the four words }

    // save states (rtl/gx_savestate.sv): the 68020's registers, a bus
    // master, this module's latches on the state bus, and the raster
    input             ss_m_req, ss_m_go,
    output            ss_m_held, ss_m_done,
    input      [ 4:0] ss_m_bidx,
    input             ss_m_bwe,
    input      [31:0] ss_m_bd,
    output     [31:0] ss_m_bq,
    input             ss_mb_req, ss_mb_we,
    input      [23:1] ss_mb_addr,
    input      [ 1:0] ss_mb_be,
    input      [15:0] ss_mb_wd,
    output            ss_mb_ack,
    output     [15:0] ss_mb_rd,
    input             ss_snap, ss_commit,
    input             ss_freeze,            // a save or load is on: the 056734 stops at an instruction
    input      [ 3:0] ss_sel,
    input             ss_en,
    input      [11:0] ss_addr,
    input             ss_we,
    input      [15:0] ss_wd,
    output     [15:0] ss_rd,
    output     [ 8:0] ss_vpos,
    output     [ 9:0] ss_hpos,
    output            ss_esc_busy, ss_dma_busy,

    // cheats (KonamiGX.sv, from the .mra): a code with its strobe in bit 128,
    // and the list's clear, from clk_sys
    input     [128:0] cheat_code,
    input             cheat_clr,

    // hiscore.v (KonamiGX.sv): while hs_hold the access unit takes nothing new;
    // while hs_on the work RAM's port is hiscore's, a byte at hs_addr (offset
    // from 0xc00000), read back on hs_q two clocks later
    input             hs_hold,
    input             hs_on,
    input      [16:0] hs_addr,
    input             hs_we,
    input      [ 7:0] hs_wd,
    output reg [ 7:0] hs_q
);

// ------------------------------------------------------------ clocks
// cpu_cen: this clk cycle ends at a clk_cpu edge. cpu_t toggles at each
// kernel edge; cpu_t_d follows a clk later; they agree in the second of the
// two clk cycles of a kernel period, the one the kernel samples at the end of.
reg  cpu_t = 0, cpu_t_d = 0;
always @(posedge clk_cpu) cpu_t <= ~cpu_t;
always @(posedge clk)     cpu_t_d <= cpu_t;
wire cpu_cen = cpu_t == cpu_t_d;
reg  [3:0] pdiv = 0;
reg  pxl_cen = 0, pxl2_cen = 0;
reg  [7:0] wrport2;
wire [3:0] pdiv_n = wrport2[1:0] == 2'd0 ? 4'd8 :    // 6 MHz
                    wrport2[1:0] == 2'd1 ? 4'd6 :    // 8 MHz
                    wrport2[1:0] == 2'd2 ? 4'd4 : 4'd3;
assign pxl_cen_o = pxl_cen;
assign pxl_div_o = pdiv_n;
// control_w (0xd58000) bits 23:16 are wrport2; bit 22 releases the sound CPU
// and DSP from reset (konamigx.cpp control_w)
assign snd_run = wrport2[6];

always @(posedge clk) begin
    pdiv     <= pdiv + 4'd1 >= pdiv_n ? 4'd0 : pdiv + 4'd1;
    pxl_cen  <= pdiv == 0;
    pxl2_cen <= pdiv == 0 || pdiv == { 1'b0, pdiv_n[3:1] };
end

// ------------------------------------------------------------ CPU
wire [31:0] a32;
wire [15:0] cpu_dout;
wire [ 1:0] busstate;
wire [ 7:0] cpu_sr;                          // T.S.0III (TG68K FlagsSR)
wire        nWr, nUDS, nLDS;
wire [ 2:0] fc;
wire [ 3:0] cacr;                           // the 68EC020's CACR (EI is bit 0)
reg  [15:0] cpu_din;
reg  [15:0] u_din;                          // the access unit's read data
reg         ready;
reg  [ 2:0] ipl_n;                          // active low, as the kernel expects
wire        mem_needed = busstate != 2'b01;
wire        fast_rdy;                       // the unit's ack, straight to the kernel
// Pause holds the kernel's clock enable low, which is a wait state as far as
// it is concerned: it stops between instructions or mid-access, and resumes
// exactly where it was. Everything else keeps running -- the video, so the
// picture stays up, and the sprite DMA, which re-reads the same list.
//
// The handshake has to be held with it. An access that completes while
// paused is acknowledged to a kernel that is not listening, so the two
// places that retire an ack on a kernel edge wait for the pause to lift as
// well; otherwise the ack is lost and the kernel repeats the access when it
// wakes -- the fault the ESC's release had (LESSONS_LEARNED).
wire        ss_hit, ss_rdy, ss_ipl7, cpu_stop;
wire [15:0] ss_din;
wire        cpu_clkena = (!mem_needed || ready || fast_rdy || ss_rdy) && !pause_cpu;
wire        cpu_take   = cpu_cen && !pause_cpu;

TG68KdotC_Kernel #(
    .SR_Read(2), .VBR_Stackframe(2), .extAddr_Mode(2),
    .MUL_Mode(2), .DIV_Mode(2), .BitField(2),
    .BarrelShifter(0), .MUL_Hardware(1),
    // Racin' Force's power-on test times the sound board's start-up with a
    // DIVS.L delay loop (0x201db2); at the kernel's 34-cycle divide it sent
    // the self-test command 1.6 s early, before the sound CPU could queue it,
    // and every sound-board chip read BAD. 75 makes the loop MAME's (rtl/cpu/tg68k/PROVENANCE.md)
    .DIVL_Wait(75)
) u_cpu (
    .clk(clk_cpu), .nReset(~rst), .clkena_in(cpu_clkena),
    .data_in(ss_hit ? ss_din : fast_rdy ? u_din : cpu_din), .IPL(ipl_n), .IPL_autovector(1'b1), .berr(1'b0),
    .CPU(2'b11),
    .addr_out(a32), .data_write(cpu_dout),
    .nWr(nWr), .nUDS(nUDS), .nLDS(nLDS),
    .busstate(busstate), .longword(), .nResetOut(), .FC(fc),
    .clr_berr(), .skipFetch(), .regin_out(), .CACR_out(cacr), .VBR_out(), .FlagsSR_out(cpu_sr),
    .stop_out(cpu_stop)
);

// Save states: the kernel's registers through its own bus (gx_ss_m68k).
// While it answers an access, the access unit never sees it.
gx_ss_m68k #(.M020(1)) u_ss_cpu (
    .clk, .rst,
    .acc(mem_needed), .take(cpu_cen && mem_needed && cpu_clkena), .a32, .wr(busstate == 2'b11),
    .fc, .dout(cpu_dout), .iack7(1'b0), .stop_in(cpu_stop),
    .req(ss_m_req), .ipl7(ss_ipl7), .hit(ss_hit), .rdy(ss_rdy), .din(ss_din),
    .held(ss_m_held), .go(ss_m_go), .done(ss_m_done),
    .b_idx(ss_m_bidx), .b_we(ss_m_bwe), .b_d(ss_m_bd), .b_q(ss_m_bq)
);

// ------------------------------------------------------------ registers
reg  [7:0] wrport1_0, wrport1_1, rdport1_3, syncen;
reg  [7:0] vram_bank;                       // K056832 m_regs[0x19], low byte
reg [15:0] esc_hi;
reg [15:0] p4_op;                           // type4_prot_w: the command word
reg        p4_op_v, p4_clk;                 // m_last_prot_op != -1, m_last_prot_clk
reg [15:0] p4_param;                        // m_last_prot_param (Rushing Heroes' screen)
reg        esc_p4;
reg        esc_fj;
reg [15:0] fjw [0:15];                      // fantjour_dma_w's eight dwords, as words
reg [ 7:0] fj_mode, fj_sz2;
reg [23:0] fj_sa, fj_da;
reg [15:0] fj_db;
reg [31:0] fj_x;

// ------------------------------------------------------------ memories
// work RAM, 0xc00000-0xc1ffff: two byte lanes of 64K
reg         wr_we_h, wr_we_l;
reg  [15:0] wr_a;
reg  [15:0] wr_d;
wire [ 7:0] wr_qh, wr_ql;
// hiscore.v borrows the port while the CPU is paused (hs_on); the 68000 is
// big-endian, so an even byte is the high lane
wire [15:0] wr_pa   = hs_on ? hs_addr[16:1] : wr_a;
wire [15:0] wr_pd   = hs_on ? { hs_wd, hs_wd } : wr_d;
wire        wr_pwh  = hs_on ? hs_we && !hs_addr[0] : wr_we_h;
wire        wr_pwl  = hs_on ? hs_we &&  hs_addr[0] : wr_we_l;
gx_sdpram #(.AW(16), .DW(8)) u_wram_h ( .clk, .we(wr_pwh), .wa(wr_pa), .d(wr_pd[15:8]), .ra(wr_pa), .q(wr_qh) );
gx_sdpram #(.AW(16), .DW(8)) u_wram_l ( .clk, .we(wr_pwl), .wa(wr_pa), .d(wr_pd[ 7:0]), .ra(wr_pa), .q(wr_ql) );
reg         hs_odd;
always @(posedge clk) begin
    hs_odd <= hs_addr[0];
    hs_q   <= hs_odd ? wr_ql : wr_qh;
end

// palette, 0xd90000-0xd97fff: 8K x 32 in four byte lanes. The colour bytes
// live in gx_mixer's palette, which the CPU writes and reads back through
// gx_video (pal_q); the x byte is RAM too (the RAM test checks it) and is
// kept here.
reg  [3:0]  pl_we;                          // { x, R, G, B }
reg  [12:0] pl_a;
reg  [15:0] pl_d;
wire [7:0]  pl_q [4];
wire [23:0] pal_q;
`ifndef GX_NO_K734
gx_sdpram #(.AW(13), .DW(8)) u_pal_x ( .clk, .we(pl_we[3]), .wa(pl_a),
    .d(pl_d[15:8]), .ra(pl_a), .q(pl_q[3]) );                           // x: high byte
`else
// soccerss's RAM test reads back bytes 2-0 of each long only; Racin' Force
// reads the byte as 0 for its sky's scroll (konamigx_palette_r)
assign pl_q[3] = 8'h00;
`endif
assign pl_q[2] = pal_q[23:16];
assign pl_q[1] = pal_q[15:8];
assign pl_q[0] = pal_q[7:0];
reg  [2:0]  pl3_we;                         // the Type 3/4 palettes, in gx_mixer
reg         pl3_sub;
reg  [15:0] pl3_d;
wire        pix_sub;
wire [23:0] pal3_q;
reg         t4_w;                           // Type 4: the palette access's word in its long
// the config on this clock: t4 reaches the mixer's pixel path, too deep to
// take straight from clk_sys (-8.7 ns in KonamiGXT34)
reg         t4 = 1'b0;
reg  [ 2:0] ps_oy = 3'd0;
reg         t1 = 1'b0, t1g = 1'b0;
always @(posedge clk) begin t4 <= t4_cfg; ps_oy <= ps_oy_cfg; t1 <= t1_cfg; t1g <= t1g_cfg; end

`ifdef GX_T34
// ------------------------------------------------------------ Type 3/4 (docs/TYPE34.md)
// konamigx.cpp gx_type3_map: 0xd90000 is plain RAM on these boards, kept in
// the Type 2 palette's RAM (gx_mixer's 888 one, which no pixel reads here);
// the palettes are at 0xe80000 (main monitor) and 0xea0000 (sub), 16 KB each,
// xRGB 555 a word (palformat 1), both in gx_mixer, which draws from the one
// for this frame's monitor.
// 0xe60000 is the PSAC2's line control, 0xe00000 its registers, 0xe40000
// the bank register, 0xec0000 the sync read: which monitor this frame is.
localparam [1:0] T3_PM = 1, T3_PS = 2, T3_LC = 3;
reg  [1:0]  t3_sel;
reg  [1:0]  t3_we;
reg  [12:0] t3_a;
reg  [15:0] t3_d;
wire [15:0] t3_lc_q;
// the line control: the CPU on one port, the K053936 (gx_psac) on the other
wire [10:0] ps_lc_addr;
wire [15:0] ps_lc_q;
gx_tdpram #(.AW(11), .DW(8)) u_t3lc_h ( .clk, .we_a(t3_we[1] && t3_sel == T3_LC), .a(t3_a[10:0]), .d(t3_d[15:8]), .qa(t3_lc_q[15:8]),
                                         .b(ps_lc_addr), .qb(ps_lc_q[15:8]) );
gx_tdpram #(.AW(11), .DW(8)) u_t3lc_l ( .clk, .we_a(t3_we[0] && t3_sel == T3_LC), .a(t3_a[10:0]), .d(t3_d[ 7:0]), .qa(t3_lc_q[ 7:0]),
                                         .b(ps_lc_addr), .qb(ps_lc_q[ 7:0]) );
// Type 4: the K053936's map, 0xf00000 (32 KB, gx_type4_map's psacram), a
// tile a word in MAME's tile_index order; gx_psac reads it on port b
reg         pm_sel;
reg  [ 1:0] pm_we;
reg  [13:0] pm_a;
wire [15:0] pm_q;
wire [13:0] ps_pm_addr;
wire [15:0] ps_pm_q;
gx_tdpram #(.AW(14), .DW(8)) u_t4pm_h ( .clk, .we_a(pm_we[1]), .a(pm_a), .d(t3_d[15:8]), .qa(pm_q[15:8]),
                                         .b(ps_pm_addr), .qb(ps_pm_q[15:8]) );
gx_tdpram #(.AW(14), .DW(8)) u_t4pm_l ( .clk, .we_a(pm_we[0]), .a(pm_a), .d(t3_d[ 7:0]), .qa(pm_q[ 7:0]),
                                         .b(ps_pm_addr), .qb(ps_pm_q[ 7:0]) );
// Type 4's palettes: word 0 { x, R } (x not kept), word 1 { G, B }
wire [15:0] t3_q = pm_sel ? pm_q : t3_sel == T3_LC ? t3_lc_q : !t4 ? pal3_q[15:0] : t4_w ? pal3_q[15:0] : { 8'h00, pal3_q[23:16] };
reg  [15:0] t3_psac [0:15];                  // the K053936's registers (0xe00000)
wire [255:0] ps_regs;
genvar gp;
generate for( gp = 0; gp < 16; gp++ ) begin : g_psreg assign ps_regs[16*gp +: 16] = t3_psac[gp]; end endgenerate
reg  [ 7:0] t3_bank = 8'd0;                  // type3_bank_w
reg         t3_frame = 1'b0;                 // the monitor this frame is drawn for (type3_sync_r)
reg         t3_lvbl_d = 1'b1;
always @(posedge clk) begin
    // every vblank, as MAME's screen update toggles it, whether or not
    // the game takes the interrupt
    t3_lvbl_d <= vid_lvbl;
    if( !vid_lvbl && t3_lvbl_d ) t3_frame <= ~t3_frame;
    if( ss_commit ) t3_frame <= ss_bq[122];
end
// The frame whose flag reads 0xffff (t3_frame 0) is the main monitor's. MAME
// draws it at the next update, when its flag has turned (screen_update_
// konamigx_left); here it is scanned out as the game draws it. Checked in
// sim/gx_main_tb from MAME's state after Start: team select in the frames
// with t3_frame 0, as MAME's main screen.
assign pix_sub = t3_frame;
`else
assign pix_sub = 1'b0;
`endif
assign vid_sub = pix_sub;

`ifdef GX_T1
// ------------------------------------------------------------ Type 1 (docs/TYPE1.md)
// konamigx.cpp gx_type1_map and racinfrc_map. The power-on test reads back
// every RAM here (scripts/mame/t1_access.lua), so each is RAM:
//   0xdc0000  the 056230's RAM, 8 KB (the LAN; no link here)
//   0xe80000  the K053936's line control, 8 KB
//   0xf80000  the 056540's line RAM, 4 KB
//   0xfc0000  the palette lookup, 128 bytes a bank (the bank register's
//             bits 15-12), bits 31-24 and 15-8 of each long
// the K053936's map RAM (0xec0000, 128 KB) is in SDRAM (t1m_, t1w_).
localparam [1:0] T1_LC = 0, T1_LR = 1, T1_LK = 2, T1_LAN = 3;
reg  [1:0]  t1_sel;
reg  [1:0]  t1_we;
reg  [11:0] t1_a;
reg  [15:0] t1_d;
wire [15:0] t1_lc_q, t1_lr_q, t1_lan_q;
wire [ 7:0] t1_lk_q;
// the second ports are the terrain renderer's (gx_t1_psac4)
gx_tdpram #(.AW(12), .DW(8)) u_t1lc_h ( .clk, .we_a(t1_we[1] && t1_sel == T1_LC), .a(t1_a), .d(t1_d[15:8]), .qa(t1_lc_q[15:8]),
                                         .b(t1v_lc_a), .qb(t1v_lc_q[15:8]) );
gx_tdpram #(.AW(12), .DW(8)) u_t1lc_l ( .clk, .we_a(t1_we[0] && t1_sel == T1_LC), .a(t1_a), .d(t1_d[ 7:0]), .qa(t1_lc_q[ 7:0]),
                                         .b(t1v_lc_a), .qb(t1v_lc_q[ 7:0]) );
gx_tdpram #(.AW(11), .DW(8)) u_t1lr_h ( .clk, .we_a(t1_we[1] && t1_sel == T1_LR), .a(t1_a[10:0]), .d(t1_d[15:8]), .qa(t1_lr_q[15:8]),
                                         .b(t1v_lr_a), .qb(t1v_lr_q[15:8]) );
gx_tdpram #(.AW(11), .DW(8)) u_t1lr_l ( .clk, .we_a(t1_we[0] && t1_sel == T1_LR), .a(t1_a[10:0]), .d(t1_d[ 7:0]), .qa(t1_lr_q[ 7:0]),
                                         .b(t1v_lr_a), .qb(t1v_lr_q[ 7:0]) );
gx_tdpram #(.AW(11), .DW(8)) u_t1lk ( .clk, .we_a(t1_we[1] && t1_sel == T1_LK), .a(t1_a[10:0]), .d(t1_d[15:8]), .qa(t1_lk_q),
                                       .b(t1v_lk_a), .qb(t1v_lk_q) );
gx_sdpram #(.AW(12), .DW(8)) u_t1lan_h ( .clk, .we(t1_we[1] && t1_sel == T1_LAN), .wa(t1_a), .d(t1_d[15:8]), .ra(t1_a), .q(t1_lan_q[15:8]) );
gx_sdpram #(.AW(12), .DW(8)) u_t1lan_l ( .clk, .we(t1_we[0] && t1_sel == T1_LAN), .wa(t1_a), .d(t1_d[ 7:0]), .ra(t1_a), .q(t1_lan_q[ 7:0]) );
wire [15:0] t1_q = t1_sel == T1_LC ? t1_lc_q : t1_sel == T1_LR ? t1_lr_q : t1_sel == T1_LK ? { t1_lk_q, 8'h00 } : t1_lan_q;
reg  [15:0] t1_k936 [0:15];                  // the K053936's registers (0xe00000)
reg  [15:0] t1_p4 [0:7];                     // the 056540's (0xe20000, write-only)
reg  [15:0] t1_bank = 16'd0;                 // type1_bank_w: HBK, CBK, BRK
assign t1v_k0 = t1_k936[0]; assign t1v_k1 = t1_k936[1]; assign t1v_k6 = t1_k936[6]; assign t1v_k7 = t1_k936[7];
assign t1v_k14 = t1_k936[14];
assign t1v_p4h = t1_p4[0]; assign t1v_p4l = t1_p4[1];
assign t1v_brk = t1_bank[15:12];
reg         t1w_seen;
reg         adc_we;
reg  [ 2:0] adc_d;
wire        adc_do;
gx_adc0834 u_adc ( .clk, .rst, .we(adc_we), .d(adc_d), .ch0(an_steer), .ch1(an_gas), .dout(adc_do) );
`else
assign t1v_k0 = 16'd0; assign t1v_k1 = 16'd0; assign t1v_k6 = 16'd0; assign t1v_k7 = 16'd0; assign t1v_k14 = 16'd0;
assign t1v_p4h = 16'd0; assign t1v_p4l = 16'd0; assign t1v_brk = 4'd0;
assign t1v_lr_q = 16'd0; assign t1v_lc_q = 16'd0; assign t1v_lk_q = 8'd0;
`endif

// ------------------------------------------------------------ video
reg         tm_reg_we, tbank_we, vram_we, vram_rd, spr_ram_cs, k46_cs, k55_we, crtc_cs;
reg  [ 1:0] k47_we, k338_we;                // byte lanes: the game writes some of these bytes alone
reg  [ 1:0] spr_ram_we, tm_be, vram_be, k46_dsn;
reg  [ 4:0] tm_addr;
reg  [15:0] bus_d16;
reg  [ 2:0] tbank_addr, k47_addr;
reg  [ 7:0] tbank_din, k55_din, crtc_din;
reg  [15:0] vram_addr;
reg  [13:1] spr_ram_addr;
reg  [ 3:0] k46_addr, k338_addr, crtc_addr;
reg  [ 5:0] k55_addr;
wire [15:0] vram_dout, spr_ram_dout;
wire        int1, int2, obj_dma_busy, obj_ln_short;
`ifdef GX_T34
wire        obj_bank = t3_bank[0];  // type3_bank_w: the list at words 0x800-0xfff
`else
// objscan (wrport1_0 bit 6): the half of sprite RAM the DMA copies. The 056734
// sets double-buffer the list, the game passing the half to write in each
// command and pointing objscan at it before vblank; MAME's C ESC writes the
// first half only, so it is used for the sets that run the chip.
wire        obj_bank = esc_chip & wrport1_0[6];
`endif
reg         obj_dma_trig;      // start the sprite DMA (below: the ESC has finished)
wire        esc_busy, esc_irq, esc_req, esc_we, esc_ack;
wire        k734_busy;
wire        list_busy = esc_busy | k734_busy;   // either ESC is writing the sprite list

// Type 1's terrain (gx_t1_psac4 in gx_video): the registers it reads and
// the second ports of the RAMs it reads (declared before gx_video)
wire [15:0] t1v_k0, t1v_k1, t1v_k6, t1v_k7, t1v_k14, t1v_p4h, t1v_p4l;
wire [ 3:0] t1v_brk;
wire [10:0] t1v_lr_a, t1v_lk_a;
wire [11:0] t1v_lc_a;
wire [15:0] t1v_lr_q, t1v_lc_q;
wire [ 7:0] t1v_lk_q;

// the tile ROM readback's address and bank (declared before gx_video, which
// drives them; used by the readback windows below)
wire [ 8:0] vct;                             // the K053252's vertical count (gx_video)
wire [22:1] rmrd_addr;
wire [31:0] tile_gfx_bank;
gx_video u_video (
    .rst, .clk, .pxl_cen, .pxl2_cen, .obj_vmirror(orient_fy), .obj_bank(obj_bank),
    .crtc_cs, .crtc_addr, .crtc_din, .crtc_dout(), .int1, .int2,
    .tm_reg_we, .tm_reg_addr(tm_addr), .tm_reg_din(bus_d16), .tm_reg_be(tm_be),
    .tbank_we, .tbank_addr, .tbank_din,
    .vram_we, .vram_rd, .vram_addr, .vram_din(bus_d16), .vram_be, .vram_dout,
    .offs_x, .offs_y,
    .tile_rom_addr, .tile_rom_cs, .tile_rom_ok, .tile_rom_data,
    .tile_rom2_addr, .tile_rom2_cs, .tile_rom2_ok, .tile_rom2_data,
    .spr_ram_cs, .spr_ram_we, .spr_ram_addr, .spr_ram_din(bus_d16), .spr_ram_dout,
    .k46_cs, .k46_we(k46_cs), .k46_addr, .k46_din(bus_d16), .k46_dsn,
    .k47_we, .k47_addr, .k47_din(bus_d16), .wrport2, .primode, .tile_bpp, .obj_layout, .obj_pri_raw, .vis_x0, .vis_w, .obj_hadj, .vis_y0, .obj_vadj,
    .obj_dma_trig(obj_dma_trig), .obj_dma_hold(list_busy), .dbg_mix, .dbg_shd, .dbg_line, .tm_blank_skip, .spr_mix_on,
    .obj_rom_addr, .obj_rom_cs, .obj_rom_ok, .obj_rom_data, .obj_pf_addr, .obj_pf_cs,
    .rmrd_addr, .tile_gfx_bank,
    .k55_we, .k55_addr, .k55_din, .k338_we, .k338_addr, .k338_din(bus_d16),
    .bg_grad(wrport1_0[5]),
    .pal_we(pl_we[2:0]), .pal_addr(pl_a), .pal_din({ pl_d[7:0], pl_d }), .pal_q,
    .pal3_we(pl3_we), .pal3_sub(pl3_sub), .pal3_din(pl3_d), .pal3_q, .t4, .ps_oy, .pix_sub,
`ifdef GX_T34
    .psac_regs(ps_regs), .psac_alt(t3_bank[4]), .psac_lc_addr(ps_lc_addr), .psac_lc_q(ps_lc_q),
    .psac_pm_addr(ps_pm_addr), .psac_pm_q(ps_pm_q),
`else
    .psac_regs(256'd0), .psac_alt(1'b0), .psac_lc_addr(), .psac_lc_q(16'd0), .psac_pm_addr(), .psac_pm_q(16'd0),
`endif
    .psm_cs, .psm_addr, .psm_ok, .psm_data, .pst_cs, .pst_addr, .pst_ok, .pst_data,
    .t1(t1), .t1g, .t1_ctrl0(t1v_k0), .t1_ctrl1(t1v_k1), .t1_ctrl6(t1v_k6), .t1_ctrl7(t1v_k7), .t1_ctrl14(t1v_k14),
    .t1_p4_hi(t1v_p4h), .t1_p4_lo(t1v_p4l), .t1_brk(t1v_brk),
    .t1_lr_addr(t1v_lr_a), .t1_lr_q(t1v_lr_q), .t1_lc_addr(t1v_lc_a), .t1_lc_q(t1v_lc_q),
    .t1_lk_addr(t1v_lk_a), .t1_lk_q(t1v_lk_q), .t1_snap(t1v_snap),
    .t1_ddr_busy, .t1_ddr_burstcnt, .t1_ddr_addr, .t1_ddr_din, .t1_ddr_be, .t1_ddr_we, .t1_ddr_rd,
    .t1_ddr_dout, .t1_ddr_dout_ready, .t1_dbg, .t1_ctl,
    .rgb, .vid_lhbl, .vid_lvbl, .vid_hs, .vid_vs, .unsupported, .obj_dma_busy, .obj_ln_short,
    .ss_vpos, .ss_hpos, .vct
);
assign ss_esc_busy = esc_busy;
assign ss_dma_busy = obj_dma_busy;

// ------------------------------------------------------------ EEPROM
wire ee_do;
wire [15:0] ss_rd_ee, ss_rd_b, ss_rd_k734;
assign ss_rd = ss_rd_ee | ss_rd_b | ss_rd_k734;
gx_eeprom93c46 u_ee (
    .rst, .clk, .blank(ee_blank), .cs(wrport1_0[1]), .sk(wrport1_0[2]), .di(wrport1_0[0]), .dout(ee_do), .dbg(dbg_ee),
    .load_we(ee_load_we), .load_addr(ee_load_addr), .load_data(ee_load_data),
    .rd_addr(ee_rd_addr), .rd_data(ee_rd_data), .written(ee_written),
    .ss_snap, .ss_commit, .ss_sel(ss_en && ss_sel == 4'd3), .ss_addr, .ss_we, .ss_wd, .ss_rd(ss_rd_ee)
);

// ------------------------------------------------------------ ESC
reg         esc_start;
reg  [23:0] esc_data;
wire [79:0] esc_dbg;
reg  [ 7:0] esc_done = 0;                    // completions (free-running)
always @(posedge clk) if( esc_irq ) esc_done <= esc_done + 1'd1;
assign dbg_esc_st = { esc_dbg[79:64], cpu_sr, esc_done, esc_dbg[63:0] };
wire [23:1] esc_addr;
wire [ 1:0] esc_be;
wire [15:0] esc_dout;

// The Type 3/4 bitstream keeps only the type 4 commands: no set of its
// generates sprites by ESC, runs Salamander 2's mode or Fantastic Journey's
// DMA, and tied off here they are not built.
`ifdef GX_T1
// the Type 1 board has no ESC
gx_esc u_escm (
    .rst, .clk, .start(1'b0), .data(esc_data), .p4(1'b0), .fj(1'b0), .fj_mode, .fj_sz2, .fj_sa, .fj_da, .fj_db, .fj_x, .busy(esc_busy), .irq(esc_irq), .dbg(esc_dbg),
    .gen_en(1'b0), .gen_src(esc_src), .gen_count(esc_count), .gen_copy(1'b0), .gen_sal2(1'b0),
`elsif GX_T34
gx_esc u_escm (
    .rst, .clk, .start(esc_start && esc_p4), .data(esc_data), .p4(1'b1), .fj(1'b0), .fj_mode, .fj_sz2, .fj_sa, .fj_da, .fj_db, .fj_x, .busy(esc_busy), .irq(esc_irq), .dbg(esc_dbg),
    .gen_en(1'b0), .gen_src(esc_src), .gen_count(esc_count), .gen_copy(1'b0), .gen_sal2(1'b0),
`else
gx_esc u_escm (
    .rst, .clk, .start(esc_start), .data(esc_data), .p4(esc_p4), .fj(esc_fj), .fj_mode, .fj_sz2, .fj_sa, .fj_da, .fj_db, .fj_x, .busy(esc_busy), .irq(esc_irq), .dbg(esc_dbg),
    .gen_en(esc_gen), .gen_src(esc_src), .gen_count(esc_count), .gen_copy(esc_copy), .gen_sal2(esc_sal2),
`endif
    .m_req(esc_req), .m_we(esc_we), .m_addr(esc_addr), .m_be(esc_be), .m_dout(esc_dout),
    .m_din(u_din), .m_ack(esc_ack)
);

// The 056734 itself, for the sets that have one: the CPU's write to
// 0xcc0000 goes to its mailbox and completes at once; the chip shares the
// bus as a master below gx_esc, which still runs fantjour's DMA. It answers
// with IRQ 4 as gx_esc does.
reg         k734_mail_we;
reg  [23:0] k734_mail;
wire        k734_irq, k734_req, k734_we, k734_ack;
wire [23:1] k734_addr;
wire [ 1:0] k734_be;
wire [15:0] k734_dout;
`ifndef GX_NO_K734
k056734 u_esc734 (
    .clk, .rst(rst | ~esc_chip),
    .s10(esc_s10), .s11n(esc_s11n), .dxor(esc_xor), .dlanes(esc_lanes),
    .mail_we(k734_mail_we), .mail_data(k734_mail), .irq(k734_irq), .busy(k734_busy),
    .m_req(k734_req), .m_we(k734_we), .m_addr(k734_addr), .m_be(k734_be), .m_dout(k734_dout),
    .m_din(u_din), .m_ack(k734_ack),
    .hold(ss_freeze), .ss_hi(ss_en && ss_sel == 4'd7), .ss_lo(ss_en && ss_sel == 4'd8), .ss_rg(ss_en && ss_sel == 4'd9),
    .ss_addr, .ss_we, .ss_wd, .ss_rd(ss_rd_k734),
    .icount(), .pc_out(), .running()
);
`else
// the Type 3/4 and Type 1 bitstreams have no 056734 (none of their sets carries one)
assign k734_irq = 1'b0; assign k734_busy = 1'b0; assign k734_req = 1'b0; assign k734_we = 1'b0;
assign k734_addr = 23'd0; assign k734_be = 2'b00; assign k734_dout = 16'd0;
assign ss_rd_k734 = 16'd0;
`endif

// ------------------------------------------------------------ JTAG reads
// A third bus master, below the ESC and the CPU: on a toggle of mem_t it
// reads the four words at mem_addr and holds them on the probe. It is how
// the board's own memory is read out (scripts/memdump.py) -- the benches
// reproduce MAME from a capture, and this is the same capture taken from
// the board instead. It steals four bus cycles, far fewer than the ESC
// takes, so a game keeps running while it is read.
// mem_t and mem_addr come from the probe's clock, not this one. The toggle
// goes through two flops before it is believed, which leaves the address
// stable for two clocks before it is sampled: taken directly, a group could
// be read at the address of the group before (the read stalled every few
// dozen groups until this was added).
reg         md_t1, md_t2;
always @(posedge clk) begin md_t1 <= mem_t; md_t2 <= md_t1; end

reg         md_s, md_busy, md_req;
reg  [ 1:0] md_w;                            // which of the four words
reg  [23:1] md_addr;
reg  [63:0] md_data;
wire        md_ack;

always @(posedge clk) begin
    if( rst ) begin
        md_busy <= 0; md_req <= 0; md_s <= md_t2; md_w <= 0;
    end else if( md_busy ) begin
        if( md_ack ) begin
            md_data[16*md_w +: 16] <= u_din;
            if( md_w == 2'd3 ) begin md_busy <= 0; md_req <= 0; end
            else begin md_w <= md_w + 2'd1; md_addr <= md_addr + 23'd1; end
        end
    end else if( md_s != md_t2 ) begin
        md_s    <= md_t2;
        md_busy <= 1; md_req <= 1; md_w <= 0;
        md_addr <= mem_addr;
    end
end
assign dbg_mem = { md_addr, !md_busy, md_data };

// CPU-side state (the block that drives it is below the unit)
localparam [1:0] C_IDLE = 0, C_BUSY = 1, C_ESC = 2, C_READY = 3;
reg  [1:0] cst;
reg        esc_seen;

// ------------------------------------------------------------ access unit
// A request is { we, addr, be, data }; the unit answers with u_din and a
// one-clock u_ack.
localparam [2:0] U_IDLE = 0, U_WAIT = 1, U_ROM = 2, U_TB2 = 3, U_SND = 4, U_GFX = 5, U_T1R = 6, U_T1W = 7;
// Type 1: a write to the LRAM or line control waits while the terrain copies them
wire        t1v_snap;
reg         t1_wpend = 1'b0;
reg  [2:0]  ust;
reg  [2:0]  ucnt;
reg         u_ack, u_esc, u_k734, u_md, u_ss;   // whose access is in progress
reg  [23:1] ua_r;                           // the request, held for the access
reg  [ 1:0] ube_r;
reg         uwe_r;
reg  [15:0] ud_r;
reg  [ 3:0] usrc;                           // where the read data comes from

localparam [3:0] R_ZERO=0, R_WRAM=1, R_PAL=2, R_VRAM=3, R_SPR=4, R_IO=5, R_SND=6, R_REGS=7, R_T3=8, R_T1=9;

// a word of an SDRAM granule, even byte high (gx_romcache's order)
function [15:0] gr_word( input [63:0] gr, input [1:0] w );
    gr_word = { gr[16*w +: 8], gr[16*w+8 +: 8] };
endfunction

reg  [15:0] io_q;

// Cheats on work RAM: values replaced as they are read, nothing written
// (rtl/cheat/cheatengine.sv), up to 16 codes (the .mra's <cheats max>)
reg  [ 1:0] ch_clr_s = 2'b00;
always @(posedge clk) ch_clr_s <= { ch_clr_s[0], cheat_clr };
wire [15:0] ch_wram;
`ifdef GX_T34
// the Type 3/4 bitstream has no cheats: not built, for room
assign ch_wram = { wr_qh, wr_ql };
`else
cheatengine_32_16 #(.ADDR_WIDTH(24), .MAX_CODES(16)) u_cheat (
    .clk, .reset(ch_clr_s[1]), .enable(1'b1), .available(), .code(cheat_code),
    .addr_in({ ua_r, 1'b0 }), .data_in({ wr_qh, wr_ql }), .data_out(ch_wram)
);
`endif


wire        cpu_req_now;
// A request is decoded on the clock it is taken, straight from its source,
// so a RAM access answers two clocks after the kernel's address -- in time
// for the next cpu_cen: one wait state, Phase 0's budget (docs/ROADMAP.md).
// ua/ube/uwe/ud are the source while idle and the held request after.
// nothing new while hiscore.v holds the work RAM (hs_hold)
wire        take_esc = ust == U_IDLE && !hs_hold && esc_req && !u_ack;
wire        take_k734 = ust == U_IDLE && !hs_hold && !take_esc && k734_req && !u_ack;
wire        take_md  = ust == U_IDLE && !hs_hold && !take_esc && !take_k734 && md_req && !u_ack;
// the save-state engine, while it holds the CPU (which then asks for nothing)
wire        take_ss  = ust == U_IDLE && !hs_hold && !take_esc && !take_k734 && !take_md && ss_mb_req && !u_ack;
wire        take_cpu = ust == U_IDLE && !hs_hold && !take_esc && !take_k734 && !take_md && !take_ss && cpu_req_now;
wire        take     = take_esc || take_k734 || take_md || take_ss || take_cpu;
wire [23:1] ua  = ust != U_IDLE ? ua_r  : take_esc ? esc_addr : take_k734 ? k734_addr : take_md ? md_addr : take_ss ? ss_mb_addr : a32[23:1];
wire [ 1:0] ube = ust != U_IDLE ? ube_r : take_esc ? esc_be   : take_k734 ? k734_be   : take_md ? 2'b11   : take_ss ? ss_mb_be   : { ~nUDS, ~nLDS };
wire        uwe = ust != U_IDLE ? uwe_r : take_esc ? esc_we   : take_k734 ? k734_we   : take_md ? 1'b0    : take_ss ? ss_mb_we   : !nWr;
wire [15:0] ud  = ust != U_IDLE ? ud_r  : take_esc ? esc_dout : take_k734 ? k734_dout : take_md ? 16'd0   : take_ss ? ss_mb_wd   : cpu_dout;
wire [23:0] ub  = { ua, 1'b0 };             // byte address of the word

// ---- the register copy, for a capture from the board
// The video chips' registers are write-only (MAME's gx map has no read
// handler for them), so scripts/mame/capture.lua rebuilds them from a tap
// on the CPU's writes. This keeps the same thing here: every write to
// those ranges, as the chips are given it, in a small RAM that only the
// memory reader (take_md, scripts/memdump.py) reads, at 0xe00000 + 2 *
// word -- nothing the game can reach. scripts/board_capture.py lays it out
// as capture.lua's reg_*.bin files, so the video benches can render the
// board's own state.
//   words 0x00-0x1f  d40000-d4003f  K056832
//         0x20-0x27  d44000-d4400f  tile bank
//         0x28-0x2b  d48000-d48007  K053246
//         0x2c-0x33  d4a010-d4a01f  K055673
//         0x34-0x43  d4c000-d4c01f  K053252
//         0x44-0xc3  d50000-d500ff  K055555
//         0xc4-0xd3  d80000-d8001f  K054338
//         0xd4-0xd5  d56000-d56003  write port 1
//         0xd6-0xd7  d58000-d58003  write port 2
reg  [8:0] rg_wa;
reg        rg_in;
always @* begin
    rg_in = 1'b1;
    if(      ub >= 24'hd40000 && ub < 24'hd40040 ) rg_wa = 9'h000 + 9'(ua[5:1]);
    else if( ub >= 24'hd44000 && ub < 24'hd44010 ) rg_wa = 9'h020 + 9'(ua[3:1]);
    else if( ub >= 24'hd48000 && ub < 24'hd48008 ) rg_wa = 9'h028 + 9'(ua[2:1]);
    else if( ub >= 24'hd4a010 && ub < 24'hd4a020 ) rg_wa = 9'h02c + 9'(ua[3:1]);
    else if( ub >= 24'hd4c000 && ub < 24'hd4c020 ) rg_wa = 9'h034 + 9'(ua[4:1]);
    else if( ub >= 24'hd50000 && ub < 24'hd50100 ) rg_wa = 9'h044 + 9'(ua[7:1]);
    else if( ub >= 24'hd80000 && ub < 24'hd80020 ) rg_wa = 9'h0c4 + 9'(ua[4:1]);
    else if( ub >= 24'hd56000 && ub < 24'hd56004 ) rg_wa = 9'h0d4 + 9'(ua[1]);
    else if( ub >= 24'hd58000 && ub < 24'hd58004 ) rg_wa = 9'h0d6 + 9'(ua[1]);
    else if( take_ss && ub >= 24'he00000 && ub < 24'he00400 ) rg_wa = ua[9:1];   // a load, raw
    else begin rg_wa = 9'd0; rg_in = 1'b0; end
end
wire        rg_we = take && uwe && rg_in && !take_md;
reg  [8:0]  rg_ra;
wire [7:0]  rg_qh, rg_ql;
gx_sdpram #(.AW(9), .DW(8)) u_rgh ( .clk, .we(rg_we && ube[1]), .wa(rg_wa), .d(ud[15:8]), .ra(rg_ra), .q(rg_qh) );
gx_sdpram #(.AW(9), .DW(8)) u_rgl ( .clk, .we(rg_we && ube[0]), .wa(rg_wa), .d(ud[ 7:0]), .ra(rg_ra), .q(rg_ql) );
assign esc_ack = u_ack && u_esc;
assign k734_ack = u_ack && u_k734;
assign md_ack  = u_ack && u_md;
assign ss_mb_ack = u_ack && u_ss;
assign ss_mb_rd  = u_din;

// The CPU addresses the packed image actually backs: the BIOS, and 0x200000
// up to the image's length. konamigx.cpp maps the whole region and leaves
// what no ROM loads as zero; here the tile graphics follow the CPU image in
// SDRAM, so a read outside these windows came back as graphics.
//
// It is not a corner: daiskiss's ESC takes a sprite's piece list from
// 0x4f0080, which is zero in MAME and tile data here, so it read a count of
// 32,497 pieces and walked them, holding the bus for frames at a time. The
// sprite list was left half written -- the stray graphics in the top-left
// corner on the board (docs/ROADMAP.md).
wire [23:0] cpu_end    = 24'h200000 + ( rom_top[23:0] - 24'h020000 );
wire        rom_backed = ub < 24'h020000 || ( ub >= 24'h200000 && ub < cpu_end );

function [7:0] gfx_byte( input [2:0] k );
    gfx_byte = gfx_data[8*k +: 8];
endfunction

// ------------------------------------------------------ ROM readback windows
// The game checksums its own graphics ROMs by reading them back through the
// chips: 0xd00000 the K056832's, 0xd4a000 the K055673's. Without them every
// ROM test reports BAD, and Crazy Cross will not go in-game.
//
// Both windows name a byte of a region whose rows are five bytes, which the
// SDRAM image holds as eight (four, then the fifth at offset 4). MAME's
// k056832 rom_read_b computes base = (o/4)*5 + (o%4)*2 and reads base, then
// base+1 on the next read of the same address -- m_rom_half, which a VRAM
// read clears. Dividing that by five to find the row is avoidable: with
// q = o/4 and r = o%4 the row and the byte within it fall out of r alone.
reg         rom_half;
reg  [ 2:0] gfx_sel;                         // byte within the granule
reg         gfx_five;                        // one byte, no rom_half toggle
reg         gfx_word;                        // a 16-bit word, not a byte

// ub is the word address; the window is read a byte at a time, so which byte
// comes from the strobe -- UDS the even one, LDS the odd. Taking ub alone
// gave the even byte for both lanes, so every other byte of the checksum was
// a repeat and the test read the ROM as something it is not.
wire [23:0] tr_ba   = ub + ( ube[1] ? 24'd0 : 24'd1 );
wire [24:0] tr_o    = 25'(tr_ba - 24'hd00000) + { tile_gfx_bank[11:0], 13'd0 };
wire [22:0] tr_q    = tr_o[24:2];
wire [ 1:0] tr_r    = tr_o[1:0];
// { row offset from q, byte within the row } for each r, and again for the
// second half (base+1)
reg  [22:0] tr_row;
reg  [ 2:0] tr_bir;
always @* begin
    // k_6bpp_rom_long_r: base = (o/4)*6 + (o%4)*2, rows of six
    if( tile_rb66 ) begin
        tr_row = tr_r == 2'd3 ? tr_q + 23'd1 : tr_q;
        tr_bir = tr_r == 2'd3 ? { 2'd0, rom_half } : { tr_r[1:0], rom_half };
    end else
    case( { rom_half, tr_r } )
        3'b000: begin tr_row = tr_q;            tr_bir = 3'd0; end
        3'b001: begin tr_row = tr_q;            tr_bir = 3'd2; end
        3'b010: begin tr_row = tr_q;            tr_bir = 3'd4; end
        3'b011: begin tr_row = tr_q + 23'd1;    tr_bir = 3'd1; end
        3'b100: begin tr_row = tr_q;            tr_bir = 3'd1; end
        3'b101: begin tr_row = tr_q;            tr_bir = 3'd3; end
        3'b110: begin tr_row = tr_q + 23'd1;    tr_bir = 3'd0; end
        3'b111: begin tr_row = tr_q + 23'd1;    tr_bir = 3'd2; end
    endcase
end
// the fifth byte of a row sits at offset 4 of its granule, the other four at 0-3
wire [26:0] tr_byte = 27'(tile_base) + 27'({ tr_row, 3'b000 }) + 27'(tr_bir);

// the sprite window: eight offsets, four words of the four-byte part and two
// bytes of the fifth-bit part (k055673_5bpp_rom_word_r)
wire [ 2:0] sr_off  = ub[3:1];
wire [22:1] sr_w    = rmrd_addr + ( sr_off == 3'd0 ? 22'd2 :
                                    sr_off == 3'd1 ? 22'd3 :
                                    sr_off == 3'd5 ? 22'd1 : 22'd0 );
// sr_w counts in words, so its value is the byte offset halved: the region
// byte is i = 2*sr_w, and a row's four bytes are the granule's first four
wire [26:0] sr_byte4 = 27'(obj_base) + 27'({ sr_w[22:2], 3'b000 }) + 27'({ sr_w[1], 1'b0 });
// cases 2,3 and 6,7: romofs/2 is a byte of the fifth-bit part, +1 for 2,3.
// romofs is rmrd_addr's own value, so romofs/2 is it shifted once more.
wire [22:0] sr_five = { 1'b0, rmrd_addr[22:2] } + ( sr_off[2] ? 23'd0 : 23'd1 );
wire [26:0] sr_byte5 = 27'(obj_base) + 27'({ sr_five, 3'b000 }) + 27'd4;
wire        sr_is5   = sr_off[1:0] == 2'd2 || sr_off[1:0] == 2'd3;

// Type 1, type1_roz_r1: 0xf00000-0xf3ffff reads gfx3 as host-order u32s, so
// the CPU's byte A is gfx3 byte (A & ~3) + 3 - A[1:0]. A word read takes the
// low lane's byte and the one above it. Open Golf reads it in play
// (PC 0x227b7c), checked against MAME's values at 0xf00100 and 0xf01280.
wire [17:0] pr_a    = 18'(ub - 24'hf00000) + ( ube[1] ? 18'd0 : 18'd1 );
wire [26:0] pr_byte = psac_base + 27'({ pr_a[17:2], 2'b11 - pr_a[1:0] });

// ------------------------------------------------------------ ROM cache
reg         cr_cs;
reg  [22:1] cr_addr;
wire        cr_ok;
wire [15:0] cr_data;
gx_romcache u_cache (
    .clk, .rst,
    .a_pre(ua[22:1]), .cs(cr_cs), .addr(cr_addr), .ok(cr_ok), .data(cr_data),
    .p_cs(rom_cs), .p_addr(rom_addr), .p_ok(rom_ok), .p_data(rom_data),
    .dbg_hits(dbg_rom_hits), .dbg_misses(dbg_rom_misses),
    .dbg_addr(dbg_rom[83:64]), .dbg_data(dbg_rom[63:0]), .peek_t, .peek_addr
);
reg  esc_started;                           // the CPU's write started the ESC

// The 68EC020's instruction cache (CACR bit 0, EI). The games run their
// power-on tests with it off -- Twin Bee from frame 244 to 827, Crazy Cross
// to 764, Dragoon Might to 1059, by MAME's CACR -- and on the board every
// instruction fetch then goes to the program ROM. gx_romcache would answer
// most of them in a clock or two, the CPU ran the tests' timeout loops far
// faster than the board, and the loops gave up waiting for the sound CPU
// (MAME underclocks the CPU for twelve seconds instead, init_posthack).
// With the cache off, an instruction fetch (FC program space) takes at
// least rom_uncached clocks from its issue. Twin Bee in the main bench with
// the real sound board: 0 and 4 stop in the sound test as the board did, 6
// and 8 pass it and reach the game; KonamiGX.sv uses 6, the board's SDRAM
// misses only adding to it. Data reads are unchanged: the
// real cache holds instructions only, so this is still faster than the
// board there.
reg  [ 4:0] rom_wc;
reg         rom_slow, rom_got;
reg  [15:0] rom_q;
reg         ss_ack2 = 1'b0;                 // save states: INT2's acknowledge, the clock after INT1's

always @(posedge clk) begin
    u_ack <= 0;
    { tm_reg_we, tbank_we, vram_we, vram_rd, spr_ram_cs, k46_cs, k55_we, crtc_cs } <= 0;
    k47_we <= 0; k338_we <= 0;
    { wr_we_h, wr_we_l } <= 0;
    pl_we <= 0; pl3_we <= 0;
`ifdef GX_T34
    t3_we <= 0; pm_we <= 0;
`endif
`ifdef GX_T1
    t1_we <= 0; adc_we <= 0;
`endif
    t1m_inval <= 0;
    snd_wr <= 0; snd_rd <= 0;
    spr_ram_we <= 0;
    k734_mail_we <= 0;
    if( rst ) begin
        ust <= U_IDLE; cr_cs <= 0; t1_wpend <= 1'b0;
        t1m_cs <= 0; t1w_req <= 0;
`ifdef GX_T1
        t1w_seen <= 0;
`endif
        wrport1_0 <= 0; wrport1_1 <= 0; wrport2 <= 0; vram_bank <= 0;
        esc_start <= 0; esc_started <= 0;
        p4_op_v <= 0; p4_clk <= 0; esc_p4 <= 0; esc_fj <= 0;
    end else case( ust )
    // the granule the readback window asked for
    U_GFX: if( gfx_ok ) begin
        gfx_cs <= 0;
        // a word from the sprite window, or the byte in the lane that asked
        u_din  <= gfx_word  ? { gfx_byte(gfx_sel + 3'd1), gfx_byte(gfx_sel) }
                : ube_r[1]  ? { gfx_byte(gfx_sel), 8'd0 }
                            : { 8'd0, gfx_byte(gfx_sel) };
        // the K056832 window alternates halves on repeated reads of the same
        // address; the K055673 window does not
        if( !gfx_five && !gfx_word ) rom_half <= ~rom_half;
        u_ack <= 1;
        ust   <= U_IDLE;
    end
    U_IDLE: begin
        if( cst == C_ESC ) esc_started <= 0;
        // the ESC while it is busy, the CPU otherwise: decode and issue
        if( take ) begin
            u_esc <= take_esc; u_k734 <= take_k734; u_md <= take_md; u_ss <= take_ss;
            ua_r <= ua; ube_r <= ube; uwe_r <= uwe; ud_r <= ud;
            ust     <= U_WAIT;
            bus_d16 <= ud;
            usrc    <= R_ZERO;
            ucnt    <= 3'd1;                     // default: done next clock
            if( take_cpu && fc == 3'b111 ) begin
                usrc <= R_ZERO;                  // interrupt acknowledge
            end else if( (take_md || take_ss) && ub >= 24'he00000 && ub < 24'he00400 ) begin
                rg_ra <= ua[9:1]; usrc <= R_REGS; ucnt <= 3'd2;      // the register copy
            end else if( take_ss && ub >= 24'he20000 && ub < 24'he40000 ) begin
                // all of the K056832's VRAM, without the bank register
                vram_addr <= ua[16:1]; vram_be <= ube;
                if( uwe ) vram_we <= 1; else vram_rd <= 1;
                usrc <= R_VRAM; ucnt <= 3'd3;
            end else if( ub < 24'h800000 ) begin
                if( rom_backed ) begin
                    cr_addr <= ua[22:1]; cr_cs <= 1; ust <= U_ROM;
                    rom_wc <= 5'd0; rom_got <= 1'b0;
                    rom_slow <= take_cpu && fc[1:0] == 2'b10 && !cacr[0];
                end else usrc <= R_ZERO;
            end else if( ub >= 24'hc00000 && ub < 24'hc20000 ) begin
                wr_a <= ua[16:1]; wr_d <= ud;
                if( uwe ) begin wr_we_h <= ube[1]; wr_we_l <= ube[0]; end
                usrc <= R_WRAM; ucnt <= 3'd2;
            end else if( fj_dma && ub >= 24'hdb0000 && ub < 24'hdb0020 ) begin
                // fantjour_dma_w: the registers, and a write to register 0's
                // top byte (the mode) starts the DMA, which holds the CPU
                // until it is done -- MAME runs it on the write, in no time
                if( uwe ) begin
                    if( ube[1] ) fjw[ua[4:1]][15:8] <= ud[15:8];
                    if( ube[0] ) fjw[ua[4:1]][ 7:0] <= ud[ 7:0];
                    if( ua[4:1] == 4'd0 && ube[1] ) begin
                        fj_mode <= ud[15:8];
                        fj_sz2  <= ube[0] ? ud[7:0] : fjw[0][7:0];
                        fj_sa   <= { fjw[2][7:0], fjw[3] };
                        fj_da   <= { fjw[7][7:0], fjw[8] };
                        fj_db   <= fjw[11];
                        fj_x    <= { fjw[12], fjw[13] };
                        esc_fj <= 1; esc_p4 <= 0; esc_start <= 1; esc_started <= 1;
                    end
                end
            end else if( prot4 && ub >= 24'hcc0000 && ub < 24'hcc0008 ) begin
                // type4_prot_w, the high word of each dword (the only writes
                // winspike makes, by a MAME write tap): 0xcc0004 is the
                // command; bit 9 of 0xcc0000 is a clock, and its falling edge
                // runs the command, once
                if( uwe && ub[2:1] == 2'b10 ) begin p4_op <= ud; p4_op_v <= 1; end
                if( uwe && ub[2:1] == 2'b00 ) begin
                    // MAME sees the word in both halves: a word whose high
                    // byte is 0 is the parameter
                    if( ud[15:8] == 8'd0 ) p4_param <= ud;
                    p4_clk <= ud[9];
                    if( p4_clk && !ud[9] && p4_op_v ) begin
                        esc_data <= { 7'd0, p4_param == 16'h0062, p4_op }; esc_p4 <= 1; esc_fj <= 0; esc_start <= 1; esc_started <= 1;
                        p4_op_v <= 0;
                    end
                end
            end else if( ub >= 24'hcc0000 && ub < 24'hcc0004 ) begin
                // esc_w: the 32-bit write arrives as two words; the second starts it
                if( uwe && !ub[1] ) esc_hi <= ud;
                if( uwe &&  ub[1] ) begin
                    if( esc_chip ) begin k734_mail <= { esc_hi[7:0], ud }; k734_mail_we <= 1; end
                    else begin esc_data <= { esc_hi[7:0], ud }; esc_p4 <= 0; esc_fj <= 0; esc_start <= 1; esc_started <= 1; end
                end
            end else if( ub >= 24'hd00000 && ub < 24'hd02000 ) begin
                // K056832 ROM readback, a byte at a time
                gfx_cs <= 1; gfx_addr <= tr_byte[26:3]; gfx_sel <= tr_byte[2:0];
                gfx_five <= 1'b0; gfx_word <= 1'b0;
                ust <= U_GFX;
            end else if( ub >= 24'hd4a000 && ub < 24'hd4a010 ) begin
                // K055673 ROM readback: four words of the four-byte part,
                // two bytes of the fifth-bit part
                gfx_cs <= 1;
                gfx_addr <= sr_is5 ? sr_byte5[26:3] : sr_byte4[26:3];
                gfx_sel  <= sr_is5 ? sr_byte5[2:0]  : sr_byte4[2:0];
                gfx_five <= sr_is5; gfx_word <= !sr_is5;
                ust <= U_GFX;
            end else if( t1 && ub >= 24'hf00000 && ub < 24'hf40000 ) begin
                gfx_cs <= 1; gfx_addr <= pr_byte[26:3]; gfx_sel <= pr_byte[2:0];
                gfx_word <= ube == 2'b11; gfx_five <= ube != 2'b11;
                ust <= U_GFX;
            end else if( t1 && ub >= 24'hf40000 && ub < 24'hf80000 ) begin
                // type1_roz_r2 indexes past the end of gfx3 (byte 0xc00000
                // on), so MAME's value is whatever follows the region; the
                // one byte it returned in play (0xf400c0) was 0
                io_q <= 16'd0;
                usrc <= R_IO;
            end else if( ub >= 24'hd20000 && ub < 24'hd24000 ) begin
                spr_ram_cs <= 1; spr_ram_addr <= ua[13:1];
                if( uwe ) spr_ram_we <= ube;
                usrc <= R_SPR; ucnt <= 3'd2;
            end else if( ub >= 24'hd40000 && ub < 24'hd40040 ) begin
                if( uwe ) begin
                    tm_reg_we <= 1; tm_addr <= ua[5:1]; tm_be <= ube;
                    if( ua[5:1] == 5'h19 && ube[0] ) vram_bank <= ud[7:0];
                end
            end else if( ub >= 24'hd44000 && ub < 24'hd44008 ) begin
                if( !uwe && guns ) begin
                    io_q <= ub[2] ? (ub[1] ? gun_v[15:0] : gun_v[31:16])
                                  : (ub[1] ? gun_h[15:0] : gun_h[31:16]);
                    usrc <= R_IO;
                end
                // konamigx_tilebank_w: one byte per lane
                if( uwe && ube[1] ) begin tbank_we <= 1; tbank_addr <= { ua[2:1], 1'b0 }; tbank_din <= ud[15:8]; end
                else if( uwe && ube[0] ) begin tbank_we <= 1; tbank_addr <= { ua[2:1], 1'b1 }; tbank_din <= ud[7:0]; end
                if( uwe && ube == 2'b11 ) ust <= U_TB2;
            end else if( ub >= 24'hd48000 && ub < 24'hd48008 ) begin
                if( uwe ) begin k46_cs <= 1; k46_addr <= { 1'b0, ua[2:1], 1'b0 }; k46_dsn <= ~ube; end
            end else if( ub >= 24'hd4a010 && ub < 24'hd4a020 ) begin
                if( uwe ) begin k47_we <= ube; k47_addr <= ua[3:1]; end
            end else if( ub >= 24'hd4c000 && ub < 24'hd4c020 ) begin
                if( uwe && ube[1] ) begin crtc_cs <= 1; crtc_addr <= ua[4:1]; crtc_din <= ud[15:8]; end
                // the vertical count, registers 0x0e (bit 8) and 0x0f, read in
                // the high byte; the others read 0, as before
                if( !uwe && ua[4:2] == 3'b111 ) begin
                    io_q <= { ua[1] ? vct[7:0] : { 7'd0, vct[8] }, 8'h00 };
                    usrc <= R_IO;
                end
            end else if( ub >= 24'hd50000 && ub < 24'hd50100 ) begin
                if( uwe && ube[1] ) begin k55_we <= 1; k55_addr <= ua[6:1]; k55_din <= ud[15:8]; end
            end else if( ub >= 24'hd52000 && ub < 24'hd52020 ) begin
                snd_addr <= ua[4:1];
                if( uwe && ube[1] ) begin snd_wr <= 1; snd_dout <= ud[15:8]; end
                if( !uwe && ube[1] ) begin snd_rd <= 1; usrc <= R_SND; ucnt <= 3'd2; end
            end else if( ub >= 24'hd56000 && ub < 24'hd56004 ) begin
                if( uwe && !ub[1] ) begin
                    if( ube[1] ) wrport1_0 <= ud[15:8];
                    if( ube[0] ) wrport1_1 <= ud[7:0];
                end
            end else if( ub >= 24'hd58000 && ub < 24'hd58004 ) begin
                if( uwe && !ub[1] && ube[0] ) wrport2 <= ud[7:0];
            end else if( ub >= 24'hd5a000 && ub < 24'hd5a004 ) begin
                io_q <= ub[1] ? { coins, rdport1_3[7:1], ee_do } : dsw;
                usrc <= R_IO;
            end else if( ub >= 24'hd5c000 && ub < 24'hd5c004 ) begin
                io_q <= ub[1] ? inputs[15:0] : inputs[31:16];
                usrc <= R_IO;
            end else if( ub >= 24'hd5e000 && ub < 24'hd5e004 ) begin
                // le2's port: bits 15-8 unknown active low, P2's trigger at bit 10
                io_q <= ub[1] ? { 5'b11111, ~(guns & gun_trig2), 2'b11, 8'h00 }
                              : { service, 8'h00 };
                usrc <= R_IO;
            end else if( ub >= 24'hd80000 && ub < 24'hd80020 ) begin
                if( uwe ) begin k338_we <= ube; k338_addr <= ua[4:1]; end
`ifdef GX_T34
            end else if( t4 && ub >= 24'hf00000 && ub < 24'hf08000 ) begin
                pm_sel <= 1'b1; pm_a <= ua[14:1]; t3_d <= ud;
                if( uwe ) pm_we <= ube;
                usrc <= R_T3; ucnt <= 3'd2;
            end else if( t4 && ((ub >= 24'he80000 && ub < 24'he88000) || (ub >= 24'hea0000 && ub < 24'hea8000)) ) begin
                // Type 4: 32 KB each, a pen a long
                pm_sel <= 1'b0;
                t3_sel <= ub[17] ? T3_PS : T3_PM; t4_w <= ub[1];
                pl_a <= ua[14:2]; pl3_d <= ud; pl3_sub <= ub[17];
                if( uwe ) pl3_we <= ub[1] ? { 1'b0, ube } : { ube[0], 2'b00 };
                usrc <= R_T3; ucnt <= 3'd2;
            end else if( t34 && ((ub >= 24'he80000 && ub < 24'he84000) || (ub >= 24'hea0000 && ub < 24'hea4000)) ) begin
                pm_sel <= 1'b0;
                t3_sel <= ub[17] ? T3_PS : T3_PM; t3_a <= ua[13:1]; t3_d <= ud;
                pl_a <= ua[13:1]; pl3_d <= ud; pl3_sub <= ub[17];
                if( uwe ) pl3_we <= { 1'b0, ube };
                usrc <= R_T3; ucnt <= 3'd2;
            end else if( t34 && ub >= 24'he60000 && ub < 24'he61000 ) begin
                pm_sel <= 1'b0;
                t3_sel <= T3_LC; t3_a <= { 2'b00, ua[11:1] }; t3_d <= ud;
                if( uwe ) t3_we <= ube;
                usrc <= R_T3; ucnt <= 3'd2;
            end else if( t34 && ub >= 24'he00000 && ub < 24'he00020 ) begin
                io_q <= t3_psac[ua[4:1]];       // RAM in konamigx.cpp: the save state reads it
                usrc <= R_IO;
                if( uwe ) begin
                    if( ube[1] ) t3_psac[ua[4:1]][15:8] <= ud[15:8];
                    if( ube[0] ) t3_psac[ua[4:1]][ 7:0] <= ud[ 7:0];
                end
            end else if( t34 && ub >= 24'he40000 && ub < 24'he40004 ) begin
                // a byte handler on bits 31:24 (umask32 ffffffff, offset 0)
                if( uwe && !ua[1] && ube[1] ) t3_bank <= ud[15:8];
            end else if( t34 && ub >= 24'hec0000 && ub < 24'hec0004 ) begin
                io_q <= t3_frame ? 16'h0000 : 16'hffff;
                usrc <= R_IO;
`endif
`ifdef GX_T1
            end else if( t1 && ub >= 24'hec0000 && ub < 24'hee0000 ) begin
                // the K053936's map RAM, in SDRAM
                if( uwe ) begin
                    t1w_req  <= 1'b1;
                    t1w_addr <= { ua[16:1], ube == 2'b01 };
                    t1w_we16 <= &ube;
                    t1w_data <= &ube ? { ud[7:0], ud[15:8] } : ube[1] ? { 8'd0, ud[15:8] } : { 8'd0, ud[7:0] };
                    ust <= U_T1W;
                end else begin
                    t1m_cs <= 1'b1; t1m_addr <= ua[16:3]; ust <= U_T1R;
                end
            end else if( t1 && ub >= 24'hdda000 && ub < 24'hddb000 ) begin
                // ADC-WRPORT: bits 24-26 CLK, DI, CS
                if( uwe && !ub[1] && ube[1] ) begin adc_we <= 1'b1; adc_d <= ud[10:8]; end
            end else if( t1 && ub >= 24'hddc000 && ub < 24'hddd000 ) begin
                // ADC-RDPORT: DO at bit 24, active low
                io_q <= ub[1] ? 16'h0000 : { 7'd0, ~adc_do, 8'h00 };
                usrc <= R_IO;
            end else if( t1 && ub >= 24'he00000 && ub < 24'he00020 ) begin
                io_q <= t1_k936[ua[4:1]];
                usrc <= R_IO;
                if( uwe ) begin
                    if( ube[1] ) t1_k936[ua[4:1]][15:8] <= ud[15:8];
                    if( ube[0] ) t1_k936[ua[4:1]][ 7:0] <= ud[ 7:0];
                end
            end else if( t1 && ub >= 24'he20000 && ub < 24'he20010 ) begin
                if( uwe ) begin
                    if( ube[1] ) t1_p4[ua[3:1]][15:8] <= ud[15:8];
                    if( ube[0] ) t1_p4[ua[3:1]][ 7:0] <= ud[ 7:0];
                end
            end else if( t1 && ub >= 24'he40000 && ub < 24'he40004 ) begin
                // a u16 handler on the 32-bit bus: either word is the register
                if( uwe ) begin
                    if( ube[1] ) t1_bank[15:8] <= ud[15:8];
                    if( ube[0] ) t1_bank[ 7:0] <= ud[ 7:0];
                end
            end else if( t1 && ((ub >= 24'he80000 && ub < 24'he82000) || (ub >= 24'hf80000 && ub < 24'hf81000) ||
                                (ub >= 24'hfc0000 && ub < 24'hfc0100) || (ub >= 24'hdc0000 && ub < 24'hdc2000)) ) begin
                t1_sel <= ub[23:16] == 8'he8 ? T1_LC : ub[23:16] == 8'hf8 ? T1_LR : ub[23:16] == 8'hfc ? T1_LK : T1_LAN;
                t1_a   <= ub[23:16] == 8'hfc ? { 1'b0, t1_bank[15:12], ua[7:1] } : ua[12:1];
                t1_d   <= ud;
                if( uwe ) begin
                    if( t1v_snap && (ub[23:16] == 8'he8 || ub[23:16] == 8'hf8) ) t1_wpend <= 1'b1;
                    else t1_we <= ube;
                end
                usrc <= R_T1; ucnt <= 3'd2;
`endif
            end else if( ub >= 24'hd90000 && ub < 24'hd98000 ) begin
                pl_a <= ua[14:2]; pl_d <= ud;
                if( uwe ) begin
                    // word 0 of the entry: x (UDS), R (LDS); word 1: G, B
                    pl_we      <= ua[1] ? { 2'b00, ube } : { ube, 2'b00 };
                end
                usrc <= R_PAL; ucnt <= 3'd2;
            end else if( ub >= 24'hda0000 && ub < 24'hda4000 ) begin
                // the window shows the page K056832 m_regs[0x19] selects
                // (change_rambank); 0xda2000 is the same page again
                vram_addr <= { (vram_bank[4:1] & 4'b1100) | { 2'b00, vram_bank[1:0] }, ua[12:1] };
                vram_be   <= ube;
                if( uwe ) vram_we <= 1; else begin vram_rd <= 1; rom_half <= 1'b0; end
                usrc <= R_VRAM; ucnt <= 3'd3;
            end
        end
    end
    U_WAIT: if( t1_wpend ) begin
`ifdef GX_T1
        if( !t1v_snap ) begin t1_we <= ube_r; t1_wpend <= 1'b0; end
`endif
    end else if( ucnt != 0 ) begin
        esc_start <= 0;
        ucnt <= ucnt - 3'd1;
        if( ucnt == 3'd1 ) begin
            case( usrc )
                // the CPU's and the ESC's reads see the cheats; the save
                // state's and the JTAG reader's see the RAM
                R_WRAM: u_din <= u_ss || u_md ? { wr_qh, wr_ql } : ch_wram;
                R_PAL:  u_din <= ua_r[1] ? { pl_q[1], pl_q[0] } : { pl_q[3], pl_q[2] };
                R_VRAM: u_din <= vram_dout;
                R_SPR:  u_din <= spr_ram_dout;
                R_IO:   u_din <= io_q;
                R_SND:  u_din <= { snd_din, 8'h00 };
                R_REGS: u_din <= { rg_qh, rg_ql };
`ifdef GX_T34
                R_T3:   u_din <= t3_q;
`endif
`ifdef GX_T1
                R_T1:   u_din <= t1_q;
`endif
                default: u_din <= 16'h0000;
            endcase
            u_ack <= 1;
            ust   <= U_IDLE;
        end
    end
    U_TB2: begin                              // the tile bank word's second byte
        tbank_we <= 1; tbank_addr <= { ua_r[2:1], 1'b1 }; tbank_din <= ud_r[7:0];
        ucnt <= 3'd1; ust <= U_WAIT;
    end
    U_ROM: begin
        if( rom_wc != 5'h1f ) rom_wc <= rom_wc + 5'd1;
        if( cr_ok ) begin cr_cs <= 0; rom_q <= cr_data; rom_got <= 1'b1; end
        if( (cr_ok || rom_got) && (!rom_slow || rom_wc >= rom_uncached) ) begin
            u_din <= cr_ok ? cr_data : rom_q; u_ack <= 1; ust <= U_IDLE;
        end
    end
`ifdef GX_T1
    // the map RAM: a read waits for its granule; a write for the arbiter to
    // take and finish it, then the read port's granules are dropped
    U_T1R: if( t1m_ok ) begin
        t1m_cs <= 1'b0;
        u_din  <= gr_word( t1m_data, ua_r[2:1] );
        u_ack  <= 1; ust <= U_IDLE;
    end
    U_T1W: if( !t1w_seen ) begin
        if( t1w_busy ) begin t1w_req <= 1'b0; t1w_seen <= 1'b1; end
    end else if( !t1w_busy ) begin
        t1w_seen <= 1'b0; t1m_inval <= 1'b1;
        u_ack <= 1; ust <= U_IDLE;
    end
`endif
    default: ust <= U_IDLE;
    endcase
    if( ss_commit )
        { wrport1_0, wrport1_1, wrport2, vram_bank, esc_hi, p4_op, p4_op_v, p4_clk, rom_half } <= ss_bq[66:0];
`ifdef GX_T34
    if( ss_commit ) t3_bank <= ss_bq[130:123];
`endif
    // The K053252's INT lines hold until acknowledged, and only a vblank
    // (an INT2 count) raises them: one that is up now but was down in the
    // state is acknowledged here, INT1 then INT2, as the game would.
    ss_ack2 <= 1'b0;
    if( ss_commit ) begin
        if( !ss_bq[121] && int1 ) begin crtc_cs <= 1; crtc_addr <= 4'd14; end
        ss_ack2 <= !ss_bq[120] && int2;
    end
    if( ss_ack2 ) begin crtc_cs <= 1; crtc_addr <= 4'd15; end
end

// ------------------------------------------------------------ the CPU side
// C_IDLE: a new access goes to the unit. On its ack: ready, unless it was
// the ESC's starting write, which waits for the ESC.
assign cpu_req_now = cst == C_IDLE && mem_needed && !ready && !esc_busy && !ss_hit;
assign fast_rdy    = cst == C_BUSY && u_ack && !u_esc && !u_k734 && !u_md && !u_ss && !esc_started;

always @(posedge clk) begin
    if( rst ) begin
        cst <= C_IDLE; ready <= 0; esc_seen <= 0;
    end else case( cst )
        C_IDLE: if( take_cpu ) cst <= C_BUSY;
        C_BUSY: if( u_ack && !u_esc && !u_k734 && !u_md && !u_ss ) begin
            cpu_din <= u_din;
            if( esc_started ) begin cst <= C_ESC; esc_seen <= 0; end
            else if( cpu_take ) cst <= C_IDLE;     // taken this clock (fast_rdy)
            else begin ready <= 1; cst <= C_READY; end
        end
        C_ESC: begin
            // gx_esc raises busy the clock after start, or never if the
            // address is not a command packet
            if( esc_busy ) esc_seen <= 1;
            if( !esc_busy ) begin ready <= 1; cst <= C_READY; end
        end
        // ready is held until a clk cycle that ends at a kernel edge: the kernel
        // samples clkena there and nowhere else. From C_BUSY that is always the
        // next cycle; from C_ESC it is whichever cycle esc_busy dropped in, and
        // on the board, with the SDRAM's odd latencies, half of those were the
        // wrong one -- the ack was lost, the kernel repeated its write, and the
        // ESC ran the same command again, for ever (LESSONS_LEARNED).
        C_READY: if( cpu_take ) begin ready <= 0; cst <= C_IDLE; end
    endcase
end

// The sprite DMA against the ESC: the K053246 starts its copy two lines after
// vblank, and either ESC -- gx_esc, or the 056734 when the game kicks it late
// in the frame -- may still be writing the list then. MAME 0.289's ESC runs
// in no time. jt053246_dma holds off while list_busy; this starts it as soon
// as the list is done, so the frame gets a whole list a little late rather
// than the last one. Whether the board's K053246 waits is not known.
reg        dma_pend, lvbl_dt, hs_dt;
reg  [1:0] hs_cnt;
always @(posedge clk) begin
    obj_dma_trig <= 0;
    lvbl_dt <= vid_lvbl;
    hs_dt   <= vid_hs;
    if( rst ) begin dma_pend <= 0; hs_cnt <= 0; end
    else begin
        if( !vid_lvbl && lvbl_dt ) hs_cnt <= 0;                       // vblank began
        else if( vid_hs && !hs_dt && hs_cnt != 2'd3 ) begin
            hs_cnt <= hs_cnt + 1'd1;
            if( hs_cnt == 2'd1 && list_busy ) dma_pend <= 1;           // the copy's moment, held off
        end
        if( dma_pend && !list_busy ) begin dma_pend <= 0; obj_dma_trig <= 1; end
        if( ss_commit ) { dma_pend, hs_cnt, lvbl_dt, hs_dt } <= ss_bq[119:115];
    end
end

// ------------------------------------------------------------ interrupts
reg  [23:0] dma_t;
reg         lvbl_l, irq3, irq4, dma_run;
reg         int1_l, int2_l, pend1, pend2;     // syncen bits 0/1, taken at an INT edge
wire        iack = cst == C_BUSY && u_ack && !u_esc && !u_k734 && !u_md && !u_ss && fc == 3'b111;
wire [ 2:0] iack_lvl = a32[3:1];
wire [23:0] dma_len = wrport2[0] ? 24'd13824 : 24'd18432;   // (256+32) / (342+42) us at 48 MHz

always @(posedge clk) begin
    if( rst ) begin
        rdport1_3 <= 8'hfc; syncen <= 0; irq3 <= 0; irq4 <= 0; dma_run <= 0; lvbl_l <= 1;
        int1_l <= 0; int2_l <= 0; pend1 <= 0; pend2 <= 0;
    end else begin
        lvbl_l <= vid_lvbl;
        int1_l <= int1; int2_l <= int2;
        // eeprom_w: syncen makes each IRQ fire at least once after it is enabled,
        // except that a write arms level 1 or 2 only while the K053252 has had
        // that interrupt acknowledged (INT1/INT2 low; mamedev/mame#16401). The
        // vblank handlers write the register before they acknowledge, the main
        // program after: Gokujou Parodius's handler writes 90 then 91 every
        // frame and its EEPROM save writes 90 to stop it, whose d56000 write
        // drops the 93C46's CS; Twin Bee and Salamander 2 arm it from the main
        // program (d1) and clear the enable before the vblank they wait for.
        if( take && uwe && ub >= 24'hd56000 && ub < 24'hd56004
            && !ub[1] && ube[0] && ud[7] )
            syncen <= syncen | { 3'b000, ud[4:2], ud[1] && !int2, ud[0] && !int1 };
        // dmastart_callback at vblank, dmaend_callback dma_len later
        if( !vid_lvbl && lvbl_l ) begin
            rdport1_3 <= rdport1_3 | 8'h02;
            dma_run <= 1; dma_t <= dma_len;
        end else if( dma_run ) begin
            if( dma_t == 0 ) begin
                dma_run <= 0;
                rdport1_3 <= rdport1_3 & ~8'h02;
                if( (wrport1_1 & 8'h84) == 8'h84 || (syncen[2] && wrport1_1[7]) ) begin
                    syncen[2] <= 0;
                    rdport1_3 <= rdport1_3 & ~8'h82;
                    irq3 <= 1;
                end
            end else dma_t <= dma_t - 24'd1;
        end
        if( (esc_irq || k734_irq) && wrport1_1[4] ) begin
            rdport1_3 <= rdport1_3 & ~8'h08;
            irq4 <= 1;
        end
        // MAME's vblank/hblank callbacks, at the INT edge: the level's
        // enable, or a set syncen bit (consumed), raises it. A syncen bit
        // waits while bit 7, the master enable, is clear. MAME lets it
        // through, and that interrupts Dragoon Might's EEPROM save (0x243b1e:
        // it clears bit 7, writes, sets it, clears it again and reads every
        // word back) mid-read: the vblank handler's watchdog write drops CS,
        // the read-back sum fails, and on the core all three tries fail.
        if( int1 && !int1_l && ((wrport1_1 & 8'h81) == 8'h81 || (syncen[0] && wrport1_1[7])) ) begin
            syncen[0] <= 0; pend1 <= 1;
        end
        if( int2 && !int2_l && ((wrport1_1 & 8'h82) == 8'h82 || (syncen[1] && wrport1_1[7])) ) begin
            syncen[1] <= 0; pend2 <= 1;
        end
        // cleared by the acknowledge cycle, or the K053252's (INT falls)
        if( (iack && iack_lvl == 3'd1) || !int1 ) pend1 <= 0;
        if( (iack && iack_lvl == 3'd2) || !int2 ) pend2 <= 0;
        if( iack && iack_lvl == 3'd3 ) irq3 <= 0;
        if( iack && iack_lvl == 3'd4 ) irq4 <= 0;
        if( ss_commit )
            { rdport1_3, syncen, irq3, irq4, dma_run, int1_l, int2_l, pend1, pend2, lvbl_l, dma_t } <= ss_bq[114:67];
    end
end

// ------------------------------------------------------------ save states
// The latches above as one vector for gx_savestate: snapped when the CPU is
// taken, committed back by each block that owns them.
// The Type 3/4 build adds the bank register and the frame flag on top.
`ifdef GX_T34
localparam SSB_W = 131;
`else
localparam SSB_W = 122;
`endif
wire [SSB_W-1:0] ss_bq;
gx_ss_vec #(.W(SSB_W)) u_ss_board (
    .clk, .snap(ss_snap),
    .d({
`ifdef GX_T34
         t3_bank, t3_frame,
`endif
         int1, int2, dma_pend, hs_cnt, lvbl_dt, hs_dt,
         rdport1_3, syncen, irq3, irq4, dma_run, int1_l, int2_l, pend1, pend2, lvbl_l, dma_t,
         wrport1_0, wrport1_1, wrport2, vram_bank, esc_hi, p4_op, p4_op_v, p4_clk, rom_half }),
    .q(ss_bq),
    .sel(ss_en && ss_sel == 4'd0), .addr(ss_addr[9:0]), .we(ss_we), .wd(ss_wd), .rd(ss_rd_b)
);

wire irq1 = pend1;
wire irq2 = pend2;
always @* begin
    ipl_n = 3'b111;
    if( irq1 ) ipl_n = ~3'd1;
    if( irq2 ) ipl_n = ~3'd2;
    if( irq3 ) ipl_n = ~3'd3;
    if( irq4 ) ipl_n = ~3'd4;
    if( ss_ipl7 ) ipl_n = 3'b000;
end

// ------------------------------------------------------------ observation
// Interrupt acknowledges per level (free-running 12-bit counters: read twice
// for a rate), wrport1_1 (the game's IRQ enable byte at 0xd56001) and the
// lines as the kernel sees them.
reg  [11:0] c_iack1, c_iack2, c_iack3, c_iack4;
always @(posedge clk) begin
    if( rst ) begin
        c_iack1 <= 0; c_iack2 <= 0; c_iack3 <= 0; c_iack4 <= 0;
    end else if( iack ) case( iack_lvl )
        3'd1: c_iack1 <= c_iack1 + 1'd1;
        3'd2: c_iack2 <= c_iack2 + 1'd1;
        3'd3: c_iack3 <= c_iack3 + 1'd1;
        3'd4: c_iack4 <= c_iack4 + 1'd1;
        default: ;
    endcase
end
assign dbg_irq = { iack, irq4, irq3, int2, int1, ipl_n, wrport1_1, c_iack4, c_iack3, c_iack2, c_iack1 };
assign dbg_esc = { cst == C_ESC, esc_busy };

// The sprite DMA: starts (obj_dma_busy rising), vblanks, and OBJSET1 (K053246
// register 5, bit 4 DMAEN) as last written and as it stood at the last vblank
// and at the last DMA start, with a count of vblanks that found DMAEN set.
reg  [ 7:0] objset1_m, objset1_vbl, objset1_dma;
reg  [11:0] c_dma, c_vbl, c_vbl_en, c_short, c_short_f, c_short_last;
reg  [ 7:0] c_dma_esc;                       // DMA starts while the ESC is writing the list
// stale: DMA starts with no new list since the last -- no gx_esc completion
// and no 056734 write to sprite RAM (its sets need not take its IRQ) -- so
// the frame shows the list before again; held: copies dma_pend made wait.
// sw_age: clocks since the 056734's last sprite RAM write; a copy within
// three lines of one counts as during (esc_busy is gx_esc's alone, so the
// hold above does not see the chip)
reg  [11:0] c_dma_stale, c_dma_held;
reg  [13:0] sw_age;
reg         esc_new, dma_pend_l;
wire        k734_spr_w = k734_ack && k734_we && k734_addr[23:14] == 10'b1101_0010_00;   // 0xd20000-0xd23fff
reg         dma_busy_l, lvbl_obs;
always @(posedge clk) begin
    dma_busy_l <= obj_dma_busy;
    lvbl_obs   <= vid_lvbl;
    dma_pend_l <= dma_pend;
    if( k46_cs && k46_addr[2:1] == 2'd2 && !k46_dsn[0] ) objset1_m <= bus_d16[7:0];
    sw_age <= k734_spr_w ? 14'd0 : &sw_age ? sw_age : sw_age + 1'd1;
    if( esc_irq || k734_spr_w ) esc_new <= 1;
    if( dma_pend && !dma_pend_l ) c_dma_held <= c_dma_held + 1'd1;
    if( obj_dma_busy && !dma_busy_l ) begin
        c_dma <= c_dma + 1'd1; objset1_dma <= objset1_m;
        if( esc_busy || sw_age < 14'd9216 ) c_dma_esc <= c_dma_esc + 1'd1;
        if( !esc_new && !esc_irq && !k734_spr_w ) c_dma_stale <= c_dma_stale + 1'd1;
        esc_new <= 0;
    end
    if( !vid_lvbl && lvbl_obs ) begin
        c_vbl <= c_vbl + 1'd1; objset1_vbl <= objset1_m;
        if( objset1_m[4] ) c_vbl_en <= c_vbl_en + 1'd1;
        c_short_last <= c_short_f; c_short_f <= 0;
    end
    if( obj_ln_short ) begin
        c_short <= c_short + 1'd1;
        c_short_f <= c_short_f + 1'd1;
    end
end
assign dbg_obj = { c_dma_esc, c_short_last, c_short, 4'd0, c_dma_held, c_dma_stale, c_vbl_en, c_vbl, c_dma };

// The last write to K054338 register 14's high byte (0xd8001c): on the
// board that byte is lost (tkmmpzdm's select screen), while the byte
// writes of the attract's fade arrive as bytes. { who (1 ESC, 2 memory
// reader, 0 CPU), byte lanes, the CPU's interrupt mask, data } in [22:0],
// the address of the CPU's last instruction fetch before it in [46:23], a
// count of such writes in [62:47].
reg [23:0] last_fetch;
always @(posedge clk)
    if( rst ) begin dbg_k338 <= 64'd0; last_fetch <= 24'd0; end
    else begin
        if( take_cpu && fc[1:0] == 2'b10 ) last_fetch <= { ua, 1'b0 };
        if( take && uwe && ub >= 24'hd8001c && ub < 24'hd8001e && ube[1] ) begin
            dbg_k338[22:0]  <= { take_md, take_esc, ube, cpu_sr[2:0], ud };
            dbg_k338[46:23] <= last_fetch;
            dbg_k338[62:47] <= dbg_k338[62:47] + 16'd1;
        end
    end

assign dbg_access = u_ack && !u_ss;       // CPU and ESC: MAME's write tap sees both
assign dbg_addr   = { ua_r, 1'b0 };
assign dbg_we     = uwe_r;
assign dbg_be     = ube_r;
assign dbg_data   = uwe_r ? ud_r : u_din;

endmodule
