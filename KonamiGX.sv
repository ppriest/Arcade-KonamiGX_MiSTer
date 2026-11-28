// SPDX-License-Identifier: GPL-3.0-or-later
//
// Konami System GX for MiSTer: the top. The board is rtl/gx_main.sv; this
// file is the MiSTer side of it -- clocks, the SDRAM image and its download,
// inputs, the OSD and the video output.
//
// Clocks (rtl/pll): clk_sys 96 MHz for the SDRAM controller, clk_vid 48 MHz
// for the board (the dot clock is 6 MHz, eight clocks a pixel) and clk_cpu
// 24 MHz for the 68EC020, all at phase 0 from one PLL, so the crossings
// between them are ordinary timed paths (gx_main.sv, gx_rom_port.sv).
//
// Sound: the sound board (gx_sound): the 68000 running the game's sound
// program, two K054539s and the TMS57002, behind the K056800 mailbox.
//
//
// The instrumented revision (KonamiGX_stp, DEBUG_ISSP) carries one ISSP
// probe, read by scripts/read_issp.py: the layout is in the instance below
// and in scripts/read_issp.tcl, kept in step by hand.

module emu
(
	`include "sys/emu_ports.vh"
);

///////// Default values for ports not used in this core /////////

assign ADC_BUS  = 'Z;
assign USER_OUT = '1;
assign {UART_RTS, UART_TXD, UART_DTR} = 0;
assign {SD_SCK, SD_MOSI, SD_CS} = 'Z;
// DDR3 has two masters: the ROM loader while a game loads, the rotator
// after. They never overlap -- the core is in reset with no picture while
// the load runs -- so the mux is on ldr_busy (at the bottom of this file).
// MISTER_FB is defined in both .qsf revisions for the rotator; its forced
// blank is unused.
assign FB_FORCE_BLANK = 0;

assign VGA_F1 = 0;
assign VGA_SCALER  = 0;
assign VGA_DISABLE = 0;
assign HDMI_FREEZE = 0;
assign HDMI_BLACKOUT = 0;
assign HDMI_BOB_DEINT = 0;

// the sound board's output (gx_sound): signed, stereo
wire [15:0] snd_aud_l, snd_aud_r;
assign AUDIO_S = 1;
assign AUDIO_L = snd_aud_l;
assign AUDIO_R = snd_aud_r;
assign AUDIO_MIX = status[107:106];   // the OSD's order is AUDIO_MIX's: stereo, 25%, 50%, mono

assign LED_DISK  = 0;
assign LED_POWER = 0;
assign LED_USER  = ioctl_download;
assign BUTTONS   = 0;

//////////////////////////////////////////////////////////////////

wire [1:0] ar = status[122:121];

`ifdef GX_T34
// HDMI: the OSD's Screen (HDMI) alone. The analog output (gx_t34_crt): the
// OSD's Screen (CRT) -- one monitor held, or the board's frames as they come
// (status 127:126: First, the default, Second, Alternate) -- unless DIP
// SW1:4, "Number of Screens" (MAME's type3 port), is at 1: then the game is
// for one monitor, the main one (the second shows its MONITOR SETTING
// notice), and the analog output holds it.
wire       one_scr;                // sw[0][3], assigned with the DIPs below
wire [2:0] scr_mode   = status[125:123] > 3'd4 ? 3'd0 : status[125:123];
wire       crt_hold   = one_scr || status[127:126] != 2'd2;
wire       crt_mon    = !one_scr && status[127:126] == 2'd1;
wire       rotate_en  = 1'b0;
wire       rotate_ccw = 1'b0;
wire       flip_180   = 1'b0;
`elsif GX_T1
// no HDMI rotation: the DDR3 port is the terrain's frame store (gx_t1_psac4),
// and no Type 1 set is vertical
wire       rotate_en  = 1'b0;
wire       rotate_ccw = 1'b0;
wire       flip_180   = 1'b0;
wire [2:0] scr_mode   = 3'd0;
`else
wire [1:0] rot_sel    = status[64:63];
wire       rotate_en  = rot_sel != 2'd0;
wire       rotate_ccw = rot_sel == 2'd2;
wire       flip_180   = status[65];
wire [2:0] scr_mode   = 3'd0;
`endif

// 288 x 224 visible, on a 4:3 screen -- 3:4 when it is turned on its side,
// 8:3 for the Type 3/4 monitors side by side, 3:2 for the two turned and
// stacked (a 3:4 picture each, two across in the frame sent)
wire       scr_rot  = scr_mode == 3'd3 || scr_mode == 3'd4;
wire [11:0] base_arx = rotate_en ? 12'd3 : scr_mode == 3'd2 ? 12'd8 : scr_rot ? 12'd3 : 12'd4;
wire [11:0] base_ary = rotate_en ? 12'd4 : scr_rot ? 12'd2 : 12'd3;
assign VIDEO_ARX = (!ar) ? base_arx : (ar - 1'd1);
assign VIDEO_ARY = (!ar) ? base_ary : 12'd0;

`include "build_id.v"
localparam CONF_STR = {
	// SS: four save-state slots of 1 MB in DDR3 from 0x3C000000 (rtl/gx_ss_ddr.sv)
	"KonamiGX;SS3C000000:100000;",
	"-;",
	"O[122:121],Aspect ratio,Original,Full Screen,[ARC1],[ARC2];",
	"O[46:44],Scandoubler Fx,None,HQ2x,CRT 25%,CRT 50%,CRT 75%;",
	// the sibling cores' Mono/None/25%/50%, with stereo first so it is the default
	"O[107:106],Audio mix,Stereo,25%,50%,Mono;",
	// HDMI only: the analog output keeps the native raster either way. Every
	// GX set is horizontal, so there is no per-set default to follow -- this
	// is for a rotated monitor, not for the game.
`ifdef GX_T34
	// the Type 3/4 monitors on HDMI (rtl/video/gx_t34_fb.sv); the analog
	// output carries the board's alternate frames as they are
	// Stacked: each monitor turned 90 degrees, main above sub, for a panel
	// turned the other way (CCW for a panel turned clockwise)
	"O[125:123],Screen (HDMI),First,Second,Both,Stacked CCW,Stacked CW;",
	// the analog output: one monitor held as the cabinet's demux board held
	// it, or the board's alternate frames as they come (one CRT flickers
	// between the two). DIP Number of Screens 1 holds the first.
	"O[127:126],Screen (CRT),First,Second,Alternate;",
`elsif GX_T1
`else
	"O[64:63],Rotation,Off,CW,CCW;",
	"O[65],Flip 180,Off,On;",
`endif
	// analog 15 kHz (rtl/video/gx_crt_chain.sv); HDMI follows it while On.
	// H2: the settings, shown while CRT Adjust is On
	"O[75],CRT Adjust,Off,On;",
	"H2O[82:76],CRT H-Position,0,+1,+2,+3,+4,+5,+6,+7,+8,+9,+10,+11,+12,+13,+14,+15,+16,+17,+18,+19,+20,+21,+22,+23,+24,+25,+26,+27,+28,+29,+30,+31,+32,+33,+34,+35,+36,+37,+38,+39,+40,+41,+42,+43,+44,+45,+46,+47,+48,-48,-47,-46,-45,-44,-43,-42,-41,-40,-39,-38,-37,-36,-35,-34,-33,-32,-31,-30,-29,-28,-27,-26,-25,-24,-23,-22,-21,-20,-19,-18,-17,-16,-15,-14,-13,-12,-11,-10,-9,-8,-7,-6,-5,-4,-3,-2,-1;",
	"H2O[88:83],CRT V-Shift,0,+1,+2,+3,+4,+5,+6,+7,+8,+9,+10,+11,+12,+13,+14,+15,+16,+17,+18,+19,+20,+21,+22,+23,+24,+25,+26,+27,+28,+29,+30,+31,-32,-31,-30,-29,-28,-27,-26,-25,-24,-23,-22,-21,-20,-19,-18,-17,-16,-15,-14,-13,-12,-11,-10,-9,-8,-7,-6,-5,-4,-3,-2,-1;",
	"H2O[93:89],CRT H-Size,0,+1,+2,+3,+4,+5,+6,+7,+8,+9,+10,+11,+12,+13,+14,+15,-16,-15,-14,-13,-12,-11,-10,-9,-8,-7,-6,-5,-4,-3,-2,-1;",
	// le2's guns (H1: shown for the gun sets): MAME's crosshair where each
	// gun points; the left stick per player -- Auto moves a pushed-full axis
	// as the d-pad does (arcade sticks on gamepad encoders), Aim is always
	// absolute (light guns), D-pad moves on any deflection; the mouse aims
	// for one player (rtl/gx_guns.sv)
	"H1O[68],Crosshair,Off,On;",
	"H1O[70:69],P1 stick,Auto,Aim,D-pad;",
	"H1O[72:71],P2 stick,Auto,Aim,D-pad;",
	"H1O[74:73],Mouse aims,P1,P2,Off;",
	// the Type 2 boards only: the Type 1 and 3/4 bitstreams leave it out
`ifndef GX_T34
`ifndef GX_T1
	"O[104],Invert P1/P2,Off,On;",
`endif
`endif
	"-;",
	// save states (docs/SAVESTATES.md): the slot, and save/restore it
	"O[100:99],Save state slot,1,2,3,4;",
	"R[101],Save state;",
	"R[102],Restore state;",
	// cheats from the .mra's <cheats> block (rtl/cheat/PROVENANCE.md)
`ifndef GX_T34
	"C,Cheats;",
`endif
	// hiscore.v (rtl/hiscore): shown when the .mra carries a hiscore.dat table
	"H3O[103],Autosave Hiscores,Off,On;",
	"-;",
	"DIP;",
	"-;",
	"R[0],Reset and close OSD;",
	// positional: bit 4 + i (Arcade-Seta_MiSTer's layout, LESSONS_LEARNED);
	// the .mra's <buttons> lists the same
	// le2: button 1 is the trigger, button 2 a reload (a shot off the screen)
	"J1,Button 1,Button 2,Button 3,Button 4,Button 5,Button 6,Start,Coin,Pause,Service;",
	"jn,A,B,X,-,-,-,Start,Select,L,R;",
	"V,v",`BUILD_DATE
};

wire forced_scandoubler;
wire   [1:0] buttons;
wire [127:0] status;
wire  [21:0] gamma_bus;

wire [31:0] joy_pad_0, joy_pad_1;       // hps_io; joystick_N adds the keyboard (gx_keyboard)
wire [31:0] joystick_0, joystick_1;
wire [31:0] joystick_2, joystick_3;      // players 3 and 4: the Type 3/4 sets (no keyboard, no swap)
wire [10:0] ps2_key;
wire [15:0] joystick_l_analog_0, joystick_l_analog_1;
wire [24:0] ps2_mouse;
wire [31:0] gun_h, gun_v;               // gx_guns, below
wire  [1:0] gun_trig;
wire        guns;                       // the set has le2's guns (gx_board_cfg)

wire        ioctl_download;
wire [15:0] ioctl_index;
wire        ioctl_wr;
wire [26:0] ioctl_addr;
wire  [7:0] ioctl_dout;
wire        ioctl_wait;
wire        ioctl_upload;
wire [15:0] ee_rd_data;                 // the NVRAM save (below, with the EEPROM load)
wire        ee_written;
reg         nv_dirty = 1'b0, nv_save = 1'b0, osd_d = 1'b0;
wire        hs_configured, hs_upload_req;    // hiscore.v, below
wire  [7:0] hs_to_hps;

hps_io #(.CONF_STR(CONF_STR)) hps_io
(
	.clk_sys(clk_sys),
	.HPS_BUS(HPS_BUS),
	.EXT_BUS(),
	.gamma_bus(gamma_bus),

	.forced_scandoubler(forced_scandoubler),

	.buttons(buttons),
	.status(status),
	.status_menumask({ 12'd0, ~hs_configured, ~status[75], ~guns, 1'b0 }),   // H1: the gun options; H2: CRT Adjust's; H3: hiscores

	.joystick_0(joy_pad_0),
	.joystick_1(joy_pad_1),
	.joystick_2(joystick_2),
	.joystick_3(joystick_3),
	.joystick_l_analog_0(joystick_l_analog_0),
	.joystick_l_analog_1(joystick_l_analog_1),
	.ps2_mouse(ps2_mouse),

	.ioctl_download(ioctl_download),
	.ioctl_index(ioctl_index),
	.ioctl_wr(ioctl_wr),
	.ioctl_addr(ioctl_addr),
	.ioctl_dout(ioctl_dout),
	.ioctl_wait(ioctl_wait),
	// the .mra's <nvram index="4">: the EEPROM's 128 bytes, then hiscore.v's
	// tables; uploaded when either asks
	.ioctl_upload(ioctl_upload),
	.ioctl_upload_req(nv_save | hs_upload_req),
	.ioctl_upload_index(8'd4),
	.ioctl_din(ioctl_addr >= 27'd128 ? hs_to_hps : ioctl_addr[0] ? ee_rd_data[7:0] : ee_rd_data[15:8]),
	.ioctl_rd(),

	.ps2_key(ps2_key)
);

wire [31:0] key_0, key_1;
wire  [1:0] svc_coin;
gx_keyboard u_keys (.clk(clk_sys), .ps2_key, .key0(key_0), .key1(key_1), .svc_coin);
// Invert P1/P2 (Type 2 only): each player's pad, keys and stick become the other's
`ifdef GX_T34
wire p_swap = 1'b0;
`elsif GX_T1
wire p_swap = 1'b0;
`else
wire p_swap = status[104];
`endif
assign joystick_0 = p_swap ? joy_pad_1 | key_1 : joy_pad_0 | key_0;
assign joystick_1 = p_swap ? joy_pad_0 | key_0 : joy_pad_1 | key_1;
wire [15:0] stick_0 = p_swap ? joystick_l_analog_1 : joystick_l_analog_0;
wire [15:0] stick_1 = p_swap ? joystick_l_analog_0 : joystick_l_analog_1;

///////////////////////   CLOCKS   ///////////////////////////////

wire clk_sys, clk_sdram_shifted, clk_vid, clk_cpu, pll_locked;

pll pll
(
	.refclk(CLK_50M),
	.rst(0),
	.outclk_0(clk_sys),
	.outclk_1(clk_sdram_shifted),
	.outclk_2(clk_vid),
	.outclk_3(clk_cpu),
	.locked(pll_locked)
);

assign SDRAM_CLK = clk_sdram_shifted;

wire reset = RESET | status[0] | buttons[1] | ~pll_locked;

// The board waits for a ROM: index 0 streamed through ioctl and the download
// over, or the fast load's copy from DDR3 finished (gx_rom_loader).
// dl_index0_seen is the index-0 download starting, streamed or not: it ends
// the 93C46's blanking, which must stop before index 2 loads its image.
wire ldr_busy;
reg  rom_loaded = 1'b0, dl_index0_seen = 1'b0, dl_seen_wr = 1'b0, ldr_busy_d = 1'b0;
reg  dl_active_d = 1'b0, ldr_pending = 1'b0, ldr_start = 1'b0, ldr_done = 1'b0;
wire dl_index0 = ioctl_download && ioctl_index == 16'd0;
always @(posedge clk_sys) begin
	ldr_busy_d  <= ldr_busy;
	dl_active_d <= dl_index0;
	ldr_start   <= 1'b0;
	if (dl_index0) dl_index0_seen <= 1'b1;
	if (dl_index0 && !dl_active_d)  begin dl_seen_wr <= 1'b0; ldr_done <= 1'b0; end
	else if (dl_index0 && ioctl_wr) dl_seen_wr <= 1'b1;          // streamed: no copy
	if (dl_seen_wr && !ioctl_download) rom_loaded <= 1'b1;
	if (ldr_busy_d && !ldr_busy)       rom_loaded <= 1'b1;
	// Seta.sv's handshake: the copy starts on the reset release after an
	// index-0 download that streamed nothing, once
	if (reset) ldr_pending <= 1'b1;
	else if (ldr_pending && !ioctl_download && !ldr_busy) begin
		ldr_pending <= 1'b0;
		if (dl_index0_seen && !dl_seen_wr && !ldr_done) begin ldr_start <= 1'b1; ldr_done <= 1'b1; end
	end
end

// a cheat list (ioctl index 255) comes during play: it does not reset the board
wire dl_reset   = ioctl_download && ioctl_index != 16'd255;
wire core_reset = reset | dl_reset | ~rom_loaded | ldr_busy;
wire mem_reset  = reset & ~ioctl_download;

// Cheats: Main_MiSTer sends the enabled codes from the .mra's <cheats> block
// on index 255, 16 bytes each, big-endian; two bytes when none is enabled.
// A code is shifted in a byte at a time, its strobe (bit 128) raised on the
// 16th byte and held until the next, so gx_main's engine (clk_vid) sees each
// one; the list is cleared while the download is at its first byte.
wire        cheat_dl = ioctl_download && ioctl_index == 16'd255;
reg [128:0] cheat_code = 129'd0;
always @(posedge clk_sys)
	if (cheat_dl && ioctl_wr) cheat_code <= { &ioctl_addr[3:0], cheat_code[119:0], ioctl_dout };
wire        cheat_clr = cheat_dl && ioctl_addr == 27'd0;

// the .mra mod byte: which set (rtl/gx_board_cfg.sv)
reg [7:0] mod_byte = 8'd0;
always @(posedge clk_sys)
	if (ioctl_wr && ioctl_index == 16'd1) mod_byte <= ioctl_dout;

// reset into the board's clock, held long
reg [3:0] rst_sr = 4'hf;
always @(posedge clk_vid) rst_sr <= { rst_sr[2:0], core_reset };
// and then while gx_snd_clear zeroes the sound board's RAMs (below)
wire clr_busy;
wire rst_vid = |rst_sr | clr_busy;

// which ROM-load path ran, and how long the DDR3 copy took (probe K)
reg [25:0] ldr_cycles = 0;       // clk_sys cycles while copying
reg [25:0] dl_cycles  = 0;       // clk_sys cycles of the index-0 download
always @(posedge clk_sys) begin
	if (ldr_start) ldr_cycles <= 0;
	else if (ldr_busy) ldr_cycles <= ldr_cycles + 1'd1;
	if (dl_index0 && !dl_active_d) dl_cycles <= 0;
	else if (dl_index0) dl_cycles <= dl_cycles + 1'd1;
end

///////////////////////   MEMORY   ///////////////////////////////

wire [25:0] tile_base, obj_base;
wire [25:0] tile_size4, obj_size4;   // bytes; Rushing Heroes' sprites need 26 bits
wire [23:0] snd_pcm;

// the fast load: DDR3 (0x30000000) to the download port as a byte stream
wire        ldr_ddr_req, ldr_ddr_busy, ldr_ddr_valid, ldr_wr, mem_wait;
wire [27:0] ldr_ddr_addr;
wire [63:0] ldr_ddr_rdata;
wire [26:0] ldr_addr;
wire  [7:0] ldr_dout;
// its side of the DDR3 mux at the bottom of this file
wire  [7:0] ldr_DDRAM_BURSTCNT, ldr_DDRAM_BE;
wire [28:0] ldr_DDRAM_ADDR;
wire [63:0] ldr_DDRAM_DIN;
wire        ldr_DDRAM_RD, ldr_DDRAM_WE;
ddram_phy u_ddram (
	.clk(clk_sys), .reset(reset),
	.DDRAM_BUSY(DDRAM_BUSY), .DDRAM_BURSTCNT(ldr_DDRAM_BURSTCNT),
	.DDRAM_ADDR(ldr_DDRAM_ADDR), .DDRAM_DOUT(DDRAM_DOUT),
	.DDRAM_DOUT_READY(DDRAM_DOUT_READY), .DDRAM_RD(ldr_DDRAM_RD),
	.DDRAM_DIN(ldr_DDRAM_DIN), .DDRAM_BE(ldr_DDRAM_BE), .DDRAM_WE(ldr_DDRAM_WE),
	.req(ldr_ddr_req), .we(1'b0), .addr(ldr_ddr_addr), .wdata(8'd0),
	.busy(ldr_ddr_busy), .valid(ldr_ddr_valid), .rdata(ldr_ddr_rdata)
);
// gx_board_cfg's (below): the loader's length for a Type 3/4 or Type 1 set
wire        t34, t4, t1, t1g;
wire  [4:0] vis_y0;
wire  [9:0] obj_vadj;
wire  [2:0] ps_oy;
wire [26:0] psac_base, psmap_base;
gx_rom_loader u_ldr (
	.clk(clk_sys), .reset(reset),
	// the stream ends after the sound board's ROMs: snd_base (where the
	// sprite spread ends) + the sound program's 0x40000 + the samples'
	// 0x400000 (build_mra's SND_CPU and SND_PCM); a Type 3 set's goes on to
	// the K053936's map, 512 KB at psmap_base (gfx4)
	.length(t34 ? { 1'b0, psmap_base } + 28'h0080000
	      : t1g ? { 1'b0, psmap_base } + 28'h0600000          // Type 1 golf: the HROM (gfx4), 6 MB
	      : t1  ? { 1'b0, psmap_base } + 28'h0300000          // Racin' Force: the HROM, 3 MB
	            : { 1'd0, 27'(obj_base) + { obj_size4, 1'b0 } + 27'h040000 + { 3'd0, snd_pcm } }),
	.start(ldr_start), .busy(ldr_busy),
	.ddr_req(ldr_ddr_req), .ddr_addr(ldr_ddr_addr), .ddr_busy(ldr_ddr_busy),
	.ddr_valid(ldr_ddr_valid), .ddr_rdata(ldr_ddr_rdata),
	.wr(ldr_wr), .addr(ldr_addr), .dout(ldr_dout), .wait_in(mem_wait)
);
wire        m_download = ioctl_download | ldr_busy;
wire [15:0] m_index    = ldr_busy ? 16'd0    : ioctl_index;
wire        m_wr       = ldr_busy ? ldr_wr   : ioctl_wr;
wire [26:0] m_addr     = ldr_busy ? ldr_addr : ioctl_addr;
wire  [7:0] m_dout     = ldr_busy ? ldr_dout : ioctl_dout;
assign ioctl_wait = mem_wait;
wire signed [7:0] offs_x [4], offs_y [4];
wire  [3:0] primode;
wire  [1:0] tile_bpp, obj_layout;
wire  [1:0] obj_pri_raw;
wire  [9:0] vis_x0;
wire  [9:0] vis_w;
wire        esc_gen, esc_copy, prot4, esc_sal2, tile_rb66, orient_fy, fj_dma;
wire        esc_chip;
wire [15:0] esc_s10;
wire  [3:0] esc_s11n;
wire [31:0] esc_xor;
wire [63:0] esc_lanes;
wire  [9:0] obj_hadj;
wire [23:0] esc_src;
wire  [8:0] esc_count;
gx_board_cfg u_cfg ( .clk(clk_sys), .game(mod_byte), .tile_base, .obj_base, .tile_size4, .obj_size4, .snd_pcm, .offs_x, .offs_y, .primode, .tile_bpp, .obj_layout, .obj_pri_raw, .vis_x0, .vis_w,
                     .obj_hadj, .esc_gen, .esc_src, .esc_count, .esc_copy, .prot4, .esc_sal2, .tile_rb66, .guns, .orient_fy, .fj_dma,
                     .esc_chip, .esc_s10, .esc_s11n, .esc_xor, .esc_lanes, .t34, .t4, .ps_oy, .psac_base, .psmap_base,
                     .t1, .t1g, .vis_y0, .obj_vadj );

wire        rom_cs, rom_ok, tile_rom_cs, tile_rom_ok, obj_rom_cs, obj_rom_ok;
wire [19:0] rom_addr;
wire [63:0] rom_data;
wire [23:0] tile_rom_addr, tile_rom2_addr;
wire        tile_rom2_cs, tile_rom2_ok;
wire [63:0] tile_rom2_data;
wire [22:0] obj_rom_addr, obj_pf_addr;
// the sound board's SDRAM client (gx_sound, below)
wire        snd_cs, snd_ok, snd_inval, snd_wreq, snd_wbusy;
// gx_sound's own, before gx_snd_clear's are muxed in
wire        s_inval, s_wreq, s_we16, x_inval_s, p_inval_s;
wire [26:0] s_waddr;
wire [15:0] s_wdata;
wire [23:0] snd_maddr;
wire [63:0] snd_mdata;
wire [26:0] snd_waddr;
wire [15:0] snd_wdata;
wire        snd_we16;
// the DSP's RAM (gx_tms57002 through gx_sound)
wire        dsp_cs, dsp_ok, dsp_inval;
// the K054539s' voices' sample reads (gx_sound)
wire        pcm_cs, pcm_ok, pcm_inval;
wire [20:0] pcm_addr;
wire [63:0] pcm_data;
// the sound 68000's RAM in SDRAM, in the Type 3/4 build (gx_sound's r_)
wire        sram_cs, sram_ok, sram_inval;
// the Type 3/4 K053936's map and tile clients (gx_psac, through gx_main)
wire        psm_cs, psm_ok;
wire [15:0] psm_addr;
wire [63:0] psm_data;
wire [ 3:0] pst_cs, pst_ok;
wire [71:0] pst_addr;
wire [255:0] pst_data;
wire [12:0] sram_addr;
wire [63:0] sram_data;
wire [14:0] dsp_addr;
wire [63:0] dsp_data;
wire        gfx_cs, gfx_ok;
wire [23:0] gfx_addr;
wire [63:0] gfx_data;
wire        obj_pf_cs;
wire [63:0] tile_rom_data, obj_rom_data;

wire        vid_lhbl, vid_lvbl, vid_hs, vid_vs, vid_sub, pxl_cen, unsupported, dbg_access;
// Type 1: the K053936's map RAM in SDRAM (gx_main)
wire        t1m_cs, t1m_ok, t1m_inval, t1w_req, t1w_we16, t1w_busy;
wire [13:0] t1m_addr;
wire [63:0] t1m_data;
wire [16:0] t1w_addr;
wire [15:0] t1w_data;
`ifndef GX_T1
wire  [7:0] an_steer = 8'h80, an_gas = 8'hff;
`endif
gx_sdram_top u_mem (
	.clk(clk_vid), .clk_mem(clk_sys), .reset(mem_reset), .init(~pll_locked),
	.SDRAM_A, .SDRAM_DQ, .SDRAM_DQML, .SDRAM_DQMH, .SDRAM_BA, .SDRAM_nCS,
	.SDRAM_nWE, .SDRAM_nRAS, .SDRAM_nCAS, .SDRAM_CKE, .SDRAM_CLK(),
	.ioctl_download(m_download), .ioctl_index(m_index), .ioctl_wr(m_wr), .ioctl_addr(m_addr),
	.ioctl_dout(m_dout), .ioctl_wait(mem_wait),
	.tile_base({ 1'b0, tile_base }), .obj_base({ 1'b0, obj_base }), .tile_size4, .obj_size4, .snd_pcm, .tile_bpp, .obj_layout,
	.cpu_cs(rom_cs), .cpu_addr(rom_addr), .cpu_ok(rom_ok), .cpu_data(rom_data),
	// gx_tilemap's rom_addr is a row index and gx_obj's a half-row index (the
	// video benches' ROM models); each is one granule
	.tile_cs(tile_rom_cs), .tile_addr(tile_rom_addr[20:0]), .tile_ok(tile_rom_ok), .tile_data(tile_rom_data),
	.tile2_cs(tile_rom2_cs), .tile2_addr(tile_rom2_addr[20:0]), .tile2_ok(tile_rom2_ok), .tile2_data(tile_rom2_data),
	.obj_cs(obj_rom_cs), .obj_addr(obj_rom_addr), .obj_ok(obj_rom_ok), .obj_data(obj_rom_data),
	.obj_pf_cs(obj_pf_cs), .obj_pf_addr(obj_pf_addr),
	.gfx_cs, .gfx_addr, .gfx_ok, .gfx_data,
	.snd_cs, .snd_addr(snd_maddr), .snd_ok, .snd_data(snd_mdata), .snd_inval,
	.snd_wreq, .snd_waddr(snd_waddr), .snd_wdata, .snd_we16, .snd_wbusy,
	.dsp_cs, .dsp_addr, .dsp_ok, .dsp_data, .dsp_inval,
	.pcm_cs, .pcm_addr, .pcm_ok, .pcm_data, .pcm_inval,
	.sram_cs, .sram_addr, .sram_ok, .sram_data, .sram_inval,
	.psac_base, .psmap_base, .psm_cs, .psm_addr, .psm_ok, .psm_data, .pst_cs, .pst_addr, .pst_ok, .pst_data,
	.t1m_cs, .t1m_addr, .t1m_ok, .t1m_data, .t1m_inval, .t1w_req, .t1w_addr, .t1w_data, .t1w_we16, .t1w_busy,
	.lvbl(vid_lvbl), .dbg_bw
);

///////////////////////   INPUTS   ///////////////////////////////
// konamigx.cpp INPUT_PORTS common, active low: a player's byte is
// left, right, up, down, B1, B2, B3, start from bit 0; P1 at 31:24, P2 at
// 23:16. joystick_N: right, left, down, up, then the J1 buttons at bit 4+i:
// B1 B2 B3 at 4-6, Start 10, Coin 11, Pause 12, Service 13.

function [7:0] player( input [31:0] j );
	// MAME bit 2 is up and bit 3 down; MiSTer's joystick bit 3 is up and 2
	// down (it had them the other way round: up and down were swapped)
	player = ~{ j[10], j[6], j[5], j[4], j[2], j[3], j[0], j[1] };   // start, B3, B2, B1, down, up, right, left
endfunction

// the low half is players 3 and 4 on the common port; dragoonj puts buttons
// 4-6 there (player 1 at bits 12-14, player 2 at 8-10), from joystick bits
// 7-9. Unpressed they read 1, as the 3/4-player inputs no set here uses.
`ifdef GX_T34
// the Type 3/4 sets are four-player (MAME: players="4" coins="4"): P3 at
// 15:8, P4 at 7:0, as the common port has them
wire [31:0] inputs  = { player(joystick_0), player(joystick_1), player(joystick_2), player(joystick_3) };
`elsif GX_T1
// racinfrc's port: Gear Shift (a toggle, button 3) at bit 26, Brake (button
// 2) at bit 27, the rest unused; all active low. The steering and the gas
// pedal are the ADC0834's (below).
reg  [1:0] gear_b = 2'b00;
reg        gear = 1'b0;
always @(posedge clk_sys) begin
	gear_b <= { gear_b[0], joystick_0[6] };
	if( gear_b == 2'b01 ) gear <= ~gear;
end
// the golf sets: opengolf's four players have one button each (bit 4 of
// their byte, as player()); ggreats2's two have Advice, Direction, Club and
// Stance, each pair left/right: Direction on the stick's left/right, Club on
// up/down, Stance on buttons 2 and 3, Advice on button 1 (MAME's port)
function [7:0] ggreats2_p( input [31:0] j );
	ggreats2_p = ~{ j[10], j[4], j[6], j[5], j[2], j[3], j[0], j[1] };
endfunction
wire [31:0] inputs  = !t1g ? { 4'hf, ~joystick_0[5], ~gear, 6'h3f, 20'hfffff } :
                      mod_byte == 8'd39 ? { ggreats2_p(joystick_0), ggreats2_p(joystick_1), 16'hffff } :
                      { player(joystick_0), player(joystick_1), player(joystick_2), player(joystick_3) };
// racinfrc: the steering (AN0, 0x38-0xc8, centre 0x80, reversed: right is
// lower) from the left stick's x, or the d-pad at full lock; the gas pedal
// (AN1, 0xff up, 0x90 down) from button 1, or the stick pushed up.
// ggreats2: AN0 and AN1 are P1's and P2's swing pedals (0xff up, 0x00 down),
// each from that player's stick pushed up, or button 4 at full. opengolf
// reads neither (MAME: unused, 0xff).
wire signed [7:0] st_x = stick_0[7:0];
wire signed [7:0] st_y = stick_0[15:8];
wire [15:0] st_m = 16'($signed(st_x) * 9'sd72);           // x * 0x48 / 128
wire [15:0] gs_m = 16'(9'(-st_y) * 9'd111);               // up * 0x6f / 128
function [7:0] swing( input signed [7:0] y, input full );
	reg [16:0] m;
	m = 17'((9'sd0 - 9'(y)) * 9'd255);                     // up * 0xff / 128
	swing = full ? 8'h00 : y < 0 ? 8'hff - m[14:7] : 8'hff;
endfunction
// registered here: the ADC takes them on clk_vid (-0.56 ns from the stick
// through the product in one clock)
reg   [7:0] an_steer = 8'h80, an_gas = 8'hff;
always @(posedge clk_sys) begin
	if( mod_byte == 8'd39 ) begin
		an_steer <= swing( stick_0[15:8], joystick_0[7] );
		an_gas   <= swing( stick_1[15:8], joystick_1[7] );
	end else if( t1g ) begin
		an_steer <= 8'hff;
		an_gas   <= 8'hff;
	end else begin
		an_steer <= joystick_0[0] ? 8'h38 : joystick_0[1] ? 8'hc8 : 8'h80 - st_m[14:7];
		an_gas   <= joystick_0[4] ? 8'h90 : st_y < 0 ? 8'hff - gs_m[14:7] : 8'hff;
	end
end
`else
wire [31:0] inputs  = { player(joystick_0), player(joystick_1),
                        1'b1, ~joystick_0[9], ~joystick_0[8], ~joystick_0[7],
                        1'b1, ~joystick_1[9], ~joystick_1[8], ~joystick_1[7], 8'hff };
`endif
// 0xd5a002: coins and service switches, active low, except bit 7: the gokuparo
// port set every set here uses declares SYSTEM_DSW bit 15 active HIGH, so it
// reads 0 (MAME reads 0xFEFF7FF7 idle; the bench gives the same). With it
// high Twin Bee Yahhoo! failed its EEPROM check on the board.
`ifdef GX_T34
// type3's port: coins 3 and 4 at bits 2-3, service 3 and 4 at 6-7, all
// active low (MAME reads the byte 0xff idle on soccerss)
wire  [7:0] coins   = ~{ joystick_3[13], joystick_2[13], svc_coin, joystick_3[11], joystick_2[11], joystick_1[11], joystick_0[11] };
`elsif GX_T1
// opengolf's port (MAME): coins 3 and 4 at bits 2-3 and service 3 and 4 at
// 6-7, active low as type3's; ggreats2 and racinfrc as the rest
wire  [7:0] coins   = t1g && mod_byte != 8'd39
                    ? ~{ joystick_3[13], joystick_2[13], svc_coin, joystick_3[11], joystick_2[11], joystick_1[11], joystick_0[11] }
                    : { 1'b0, ~{ 1'b0, svc_coin, 2'b00, joystick_1[11], joystick_0[11] } };
`else
wire  [7:0] coins   = { 1'b0, ~{ 1'b0, svc_coin, 2'b00, joystick_1[11], joystick_0[11] } };  // bit 0 coin 1, bit 1 coin 2, bits 4-5 service coins
`endif
// bit 3: the service switch; bit 2: le2's player 1 trigger (SERVICE 0x04000000)
wire  [7:0] service = ~{ 4'b0000, joystick_0[13] | joystick_1[13], guns & gun_trig[0], 2'b00 };

// The 93C46: blank (swept to all ones) from configuration until the ROM
// download starts, then the set's default image (ioctl index 2, the .mra's
// <rom index="2">: MAME's "eeprom" region, big-endian words, which most sets
// ship "to prevent game booting with error") loaded a word at a time. The
// board is in reset throughout. A later reset does not blank it, so the
// contents survive an OSD reset. The saved EEPROM, the .mra's <nvram
// index="4">, arrives the same way after the ROM and overwrites the default.
// ioctl_wr is a clk_sys pulse; the write enable is held two clk_sys cycles so
// the 48 MHz part sees it.
reg  [1:0] ee_we_s = 0;
reg  [5:0] ee_a;
reg  [7:0] ee_hi;
reg [15:0] ee_d;
always @(posedge clk_sys) begin
	ee_we_s <= { ee_we_s[0], 1'b0 };
	if (ioctl_wr && (ioctl_index == 16'd2 || ioctl_index == 16'd4) && !ioctl_addr[24:7]) begin
		if (!ioctl_addr[0]) ee_hi <= ioctl_dout;
		else begin ee_we_s <= 2'b11; ee_a <= ioctl_addr[6:1]; ee_d <= { ee_hi, ioctl_dout }; end
	end
end
wire ee_we = |ee_we_s;
wire ee_blank = rst_vid & ~dl_index0_seen;

// NVRAM save: the HPS reads the EEPROM back into the .mra's <nvram> file
// (config/nvram) when asked, which is when the OSD opens after the game has
// written it -- Arcade-JalecoMS32_MiSTer's shape. The upload reads
// ioctl_addr's byte, big-endian words as the load. ee_written is a clk_vid
// pulse, two clk_sys cycles.
always @(posedge clk_sys) begin
	osd_d   <= OSD_STATUS;
	nv_save <= 1'b0;
	if (ee_written) nv_dirty <= 1'b1;
	if (OSD_STATUS && !osd_d && nv_dirty) begin
		nv_save  <= 1'b1;
		nv_dirty <= 1'b0;
	end
end

// <switches> (ioctl index 254): byte 0 = SW1 (0xd5a000), byte 1 = SW2
// (0xd5a001), as build_mra.py writes them from the driver's SYSTEM_DSW port
reg [7:0] sw[2];
initial begin sw[0] = 8'hfe; sw[1] = 8'hff; end       // common's defaults, until the .mra's arrive
always @(posedge clk_sys)
	if (ioctl_wr && ioctl_index == 16'd254 && !ioctl_addr[24:1]) sw[ioctl_addr[0]] <= ioctl_dout;
wire [15:0] dsw = { sw[0], sw[1] };
`ifdef GX_T34
assign one_scr = sw[0][3];             // DIP SW1:4, Number of Screens: 1
`endif

///////////////////////   THE BOARD   ////////////////////////////

wire        snd_wr, snd_rd;
wire  [3:0] snd_addr;
wire  [7:0] snd_dout, snd_din;

wire [23:0] rgb, dbg_addr;
wire  [3:0] pxl_div;
// The sound board: the K056800 with the sound CPU behind it running the
// real program, held in reset until the main CPU releases it.
wire        snd_run;
wire  [7:0] k8_host;
assign snd_din = k8_host;

wire        k8_wr, k8_rd, k8_irq;
wire  [2:0] k8_addr;
wire  [7:0] k8_din, k8_dout;
gx_k056800 u_k056800 (
	.clk(clk_vid), .rst(rst_vid),
	.h_wr(snd_wr), .h_rd(snd_rd), .h_addr(snd_addr[2:0]),
	.h_din(snd_dout), .h_dout(k8_host),
	.s_wr(k8_wr), .s_rd(k8_rd), .s_addr(k8_addr), .s_din(k8_din), .s_dout(k8_dout),
	.irq(k8_irq), .dbg(k8_dbg),
	.ss_snap, .ss_commit, .ss_sel(ss_en && ss_sel == 4'd2), .ss_addr, .ss_we, .ss_wd, .ss_rd(ss_rd_k8)
);

wire [63:0] snd_dbg, dsp_dbg;

// save states: the engine's wires (gx_savestate below gx_main)
wire        ss_busy, ss_own, ss_snap, ss_commit, ss_freeze, ss_en, ss_we, ss_step;
wire [ 3:0] ss_sel;
wire [11:0] ss_addr;
wire [15:0] ss_wd, ss_rd_main, ss_rd_snd, ss_rd_k8;
wire        ss_m_req, ss_m_go, ss_m_held, ss_m_done, ss_m_bwe;
wire        ss_s_req, ss_s_go, ss_s_held, ss_s_done, ss_s_bwe;
wire [ 4:0] ss_m_bidx, ss_s_bidx;
wire [31:0] ss_m_bd, ss_m_bq, ss_s_bd, ss_s_bq;
wire        ss_mb_req, ss_mb_we, ss_mb_ack, ss_sb_req, ss_sb_we, ss_sb_ack, ss_sd_req, ss_sd_we, ss_sd_ack;
wire [23:1] ss_mb_addr, ss_sb_addr;
wire [ 1:0] ss_mb_be;
wire [15:0] ss_mb_wd, ss_mb_rd, ss_sb_wd, ss_sb_rd, ss_sd_wd, ss_sd_rd;
wire [17:0] ss_sd_addr;
wire [ 8:0] ss_vpos;
wire [ 9:0] ss_hpos;
wire        ss_esc_busy, ss_dma_busy;
wire        sl_start, sl_save, sl_wv, sl_wready, sl_end, sl_idle, sl_rv, sl_rtake;
wire [15:0] sl_wd, sl_rd;
wire [31:0] sl_words;
wire  [7:0] ss_DDRAM_BURSTCNT, ss_DDRAM_BE;
wire [28:0] ss_DDRAM_ADDR;
wire [63:0] ss_DDRAM_DIN;
wire        ss_DDRAM_RD, ss_DDRAM_WE;
wire [31:0] snd_ovr;
wire [49:0] k8_dbg;
// the sound board's RAMs zeroed after each reset, gx_sound held meanwhile
wire        clr_inval, clr_wreq;
wire [26:0] clr_waddr;
gx_snd_clear u_snd_clear (
	.clk(clk_vid), .hold(|rst_sr),
	.snd_base(27'(obj_base) + { obj_size4, 1'b0 }), .snd_pcm,
	.busy(clr_busy), .inval(clr_inval),
	.w_req(clr_wreq), .w_addr(clr_waddr), .w_busy(snd_wbusy)
);
assign snd_wreq  = clr_busy ? clr_wreq  : s_wreq;
assign snd_waddr = clr_busy ? clr_waddr : s_waddr;
assign snd_wdata = clr_busy ? 16'd0     : s_wdata;
assign snd_we16  = clr_busy ? 1'b1      : s_we16;
assign snd_inval = s_inval   | clr_inval;
assign dsp_inval = x_inval_s | clr_inval;
assign pcm_inval = p_inval_s | clr_inval;

`ifdef DEBUG_ISSP
wire  [7:0] dsp_src;                    // probe D: [0] restarts the DSP's overrun counts
`else
wire  [7:0] dsp_src = 8'd0;
`endif
gx_sound u_sound (
	.clk(clk_vid), .clk_cpu(clk_cpu), .rst(rst_vid || !snd_run), .rst_chip(rst_vid),
	// where the sprite region's spread ends (gx_sdram_top's snd_base)
	.snd_base(27'(obj_base) + { obj_size4, 1'b0 }), .snd_pcm,
	.m_cs(snd_cs), .m_addr(snd_maddr), .m_ok(snd_ok), .m_data(snd_mdata), .m_inval(s_inval),
	.w_req(s_wreq), .w_addr(s_waddr), .w_data(s_wdata), .w_we16(s_we16), .w_busy(snd_wbusy),
	.x_cs(dsp_cs), .x_addr(dsp_addr), .x_ok(dsp_ok), .x_data(dsp_data), .x_inval(x_inval_s),
	.p_cs(pcm_cs), .p_addr(pcm_addr), .p_ok(pcm_ok), .p_data(pcm_data), .p_inval(p_inval_s),
	.r_cs(sram_cs), .r_addr(sram_addr), .r_ok(sram_ok), .r_data(sram_data), .r_inval(sram_inval),
	.aud_l(snd_aud_l), .aud_r(snd_aud_r),
	.k8_wr, .k8_rd, .k8_addr, .k8_din, .k8_dout, .k8_irq,
	.dbg(snd_dbg), .dsp_dbg, .ovr_dbg(snd_ovr), .dsp_dbg_clr(dsp_src[0]),
	.tr_valid(), .tr_data(),
	.ss_s_req, .ss_s_go, .ss_s_held, .ss_s_done, .ss_s_bidx, .ss_s_bwe, .ss_s_bd, .ss_s_bq,
	.ss_sb_req, .ss_sb_we, .ss_sb_addr, .ss_sb_wd, .ss_sb_ack, .ss_sb_rd,
	.ss_sd_req, .ss_sd_we, .ss_sd_addr, .ss_sd_wd, .ss_sd_ack, .ss_sd_rd,
	.ss_freeze, .ss_snap, .ss_commit, .ss_step, .ss_sel, .ss_en, .ss_addr, .ss_we, .ss_wd, .ss_rd(ss_rd_snd)
);
wire [15:0] dbg_rom_hits, dbg_rom_misses;
wire [63:0] dbg_ee, dbg_irq;
wire [95:0] dbg_esc_st;
wire [95:0] dbg_obj;
wire [63:0] dbg_k338;
wire [135:0] dbg_shd;
wire [111:0] dbg_mix;
wire [203:0] dbg_line;
wire [263:0] dbg_bw;                     // gx_sdram_top: the SDRAM's use per frame (probe B)
wire [83:0] dbg_rom;
wire [ 1:0] dbg_esc;

// The sources the ISSP probes below drive, and the probe the JTAG memory
// read answers on. They are used by the instance above, which is in both
// revisions, so they are declared here and tied off when the probes are
// compiled out.
`ifdef DEBUG_ISSP
wire [31:0] peek_src;
wire [31:0] mem_src;
wire  [7:0] line_src;                   // probe T: [0] turns gx_tilemap's blank-row skip off
`else
wire [31:0] peek_src = 32'd0;
wire [31:0] mem_src  = 32'd0;
`ifdef DEBUG_ISSP_LINE
wire  [7:0] line_src;
`else
wire  [7:0] line_src = 8'd0;
`endif
`endif
wire [87:0] dbg_mem;

// Pause: joystick bit 12, the position the conf string's button list and the
// .mra's <buttons> give Pause (bit 4 + its index). It toggles, either pad,
// and holds the 68020 where it is; the video keeps running, so the picture
// stays up.
wire pause_btn = joystick_0[12] | joystick_1[12];
reg  pause_btn_d = 1'b0, pause_cpu = 1'b0;
always @(posedge clk_sys) begin
	pause_btn_d <= pause_btn;
	if (reset)                         pause_cpu <= 1'b0;
	else if (pause_btn & ~pause_btn_d) pause_cpu <= ~pause_cpu;
end

// hiscore.v (rtl/hiscore/PROVENANCE.md): MAME's hiscore.dat entries from the
// .mra's <rom index="3">, restored into work RAM after the game has written
// its own table, and read back when the OSD opens. Its dump shares the
// <nvram index="4"> file with the EEPROM, after the EEPROM's 128 bytes, so the
// module sees index 4 from byte 128 and addresses from there. It runs on
// clk_vid with the work RAM (gx_main's hs_* port, a byte two clocks after its
// address); ioctl_wr is held two clk_sys cycles so it sees each byte once.
wire [16:0] hs_addr;
wire  [7:0] hs_wd, hs_q;
wire        hs_we, hs_rd, hs_wi, hs_pause;
wire        hs_nv = ioctl_index == 16'd4;
reg         hs_wr_d = 1'b0;
always @(posedge clk_sys) hs_wr_d <= ioctl_wr;
`ifdef GX_T34
// no Type 3/4 set has a hiscore.dat table: not built, for room
assign hs_configured = 1'b0; assign hs_upload_req = 1'b0; assign hs_to_hps = 8'd0;
assign hs_addr = 17'd0; assign hs_wd = 8'd0; assign hs_we = 1'b0; assign hs_rd = 1'b0;
assign hs_wi = 1'b0; assign hs_pause = 1'b0;
`else
hiscore #(
	.HS_ADDRESSWIDTH(17),               // work RAM, 0xc00000-0xc1ffff: the entry's low 17 bits
	.HS_SCOREWIDTH(9),                  // up to 512 bytes (salmndr2: 310)
	.CFG_ADDRESSWIDTH(2),               // up to 4 entries a set (gokuparo: 3)
	.CFG_LENGTHWIDTH(2)                 // salmndr2's entry is 310 bytes
) u_hiscore (
	.clk(clk_vid),
	.paused(pause_cpu | hs_pause),
	.reset(rst_vid),
	.autosave(status[103]),
	.ioctl_upload(ioctl_upload),
	.ioctl_upload_req(hs_upload_req),
	.ioctl_download(ioctl_download),
	.ioctl_wr(ioctl_wr | hs_wr_d),
	.ioctl_addr(hs_nv ? ioctl_addr[24:0] - 25'd128 : ioctl_addr[24:0]),
	.ioctl_index(hs_nv && ioctl_addr < 27'd128 ? 8'hfe : ioctl_index[7:0]),
	.OSD_STATUS(OSD_STATUS),
	.data_from_hps(ioctl_dout),
	.data_from_ram(hs_q),
	.ram_address(hs_addr),
	.data_to_hps(hs_to_hps),
	.data_to_ram(hs_wd),
	.ram_write(hs_we),
	.ram_intent_read(hs_rd),
	.ram_intent_write(hs_wi),
	.pause_cpu(hs_pause),
	.configured(hs_configured)
);
`endif

wire        t1_DDRAM_WE, t1_DDRAM_RD;
wire  [7:0] t1_DDRAM_BURSTCNT, t1_DDRAM_BE;
wire [28:0] t1_DDRAM_ADDR;
wire [63:0] t1_DDRAM_DIN;
wire [159:0] t1_dbg;
wire [  7:0] t1_ctl;                 // probe P's source: bit 0 stops the terrain's SDRAM fetches
gx_main u_board (
	.rst(rst_vid), .clk(clk_vid), .clk_cpu(clk_cpu),
	.rom_cs, .rom_addr, .rom_ok, .rom_data,
	.tile_rom_addr, .tile_rom_cs, .tile_rom_ok, .tile_rom_data,
	.tile_rom2_addr, .tile_rom2_cs, .tile_rom2_ok, .tile_rom2_data,
	.obj_rom_addr, .obj_rom_cs, .obj_rom_ok, .obj_rom_data, .obj_pf_addr, .obj_pf_cs,
	.snd_wr, .snd_rd, .snd_addr, .snd_dout, .snd_din,
	.inputs, .coins, .dsw, .service,
	.ee_blank(ee_blank), .ee_load_we(ee_we), .ee_load_addr(ee_a), .ee_load_data(ee_d),
	.ee_rd_addr(ioctl_addr[6:1]), .ee_rd_data(ee_rd_data), .ee_written(ee_written),
	.offs_x, .offs_y, .primode, .tile_bpp, .obj_layout, .obj_pri_raw, .vis_x0, .vis_w, .obj_hadj, .esc_gen, .esc_src, .esc_count, .esc_copy, .prot4, .esc_sal2, .tile_rb66,
	.guns, .gun_h, .gun_v, .gun_trig2(guns & gun_trig[1]), .orient_fy, .fj_dma, .rom_uncached(5'd6),
	.esc_chip, .esc_s10, .esc_s11n, .esc_xor, .esc_lanes, .t34, .t4_cfg(t4), .ps_oy_cfg(ps_oy),
	.t1_cfg(t1), .t1g_cfg(t1g), .vis_y0, .obj_vadj, .an_steer, .an_gas,
	.t1m_cs, .t1m_addr, .t1m_ok, .t1m_data, .t1m_inval, .t1w_req, .t1w_addr, .t1w_data, .t1w_we16, .t1w_busy,
	.rgb, .vid_lhbl, .vid_lvbl, .vid_hs, .vid_vs, .vid_sub,
	.psm_cs, .psm_addr, .psm_ok, .psm_data, .pst_cs, .pst_addr, .pst_ok, .pst_data,
	// Type 1's terrain frame store: the DDR3 port, held off it as the rotator is
	.t1_ddr_busy(DDRAM_BUSY | ldr_busy | ss_own), .t1_ddr_burstcnt(t1_DDRAM_BURSTCNT),
	.t1_ddr_addr(t1_DDRAM_ADDR), .t1_ddr_din(t1_DDRAM_DIN), .t1_ddr_be(t1_DDRAM_BE),
	.t1_ddr_we(t1_DDRAM_WE), .t1_ddr_rd(t1_DDRAM_RD),
	.t1_ddr_dout(DDRAM_DOUT), .t1_ddr_dout_ready(DDRAM_DOUT_READY & ~ldr_busy & ~ss_own), .t1_dbg(t1_dbg), .t1_ctl(t1_ctl),
	.pxl_cen_o(pxl_cen), .pxl_div_o(pxl_div), .unsupported,
	.dbg_addr(dbg_addr), .dbg_access(dbg_access), .dbg_we(), .dbg_be(), .dbg_data(),
	.dbg_ee(dbg_ee), .dbg_rom_hits(dbg_rom_hits), .dbg_rom_misses(dbg_rom_misses), .dbg_irq(dbg_irq), .dbg_esc(dbg_esc), .dbg_esc_st(dbg_esc_st), .dbg_obj(dbg_obj), .dbg_k338(dbg_k338), .dbg_shd(dbg_shd), .dbg_mix(dbg_mix), .dbg_line(dbg_line), .tm_blank_skip(!line_src[0]), .spr_mix_on(1'b1), .dbg_rom(dbg_rom),
	.peek_t(peek_src[0]), .peek_addr(peek_src[31:12]),
	.rom_top(tile_base), .pause_cpu((pause_cpu | hs_pause) & ~ss_busy), .snd_run,
	.tile_base, .obj_base, .psac_base, .gfx_cs, .gfx_addr, .gfx_ok, .gfx_data,
	.mem_t(mem_src[0]), .mem_addr(mem_src[31:9]), .dbg_mem(dbg_mem),
	.ss_m_req, .ss_m_go, .ss_m_held, .ss_m_done, .ss_m_bidx, .ss_m_bwe, .ss_m_bd, .ss_m_bq,
	.ss_mb_req, .ss_mb_we, .ss_mb_addr, .ss_mb_be, .ss_mb_wd, .ss_mb_ack, .ss_mb_rd,
	.ss_snap, .ss_commit, .ss_freeze, .ss_sel, .ss_en, .ss_addr, .ss_we, .ss_wd, .ss_rd(ss_rd_main),
	.ss_vpos, .ss_hpos, .ss_esc_busy, .ss_dma_busy,
	.cheat_code, .cheat_clr,
	.hs_hold(hs_pause), .hs_on(hs_rd | hs_wi), .hs_addr, .hs_we, .hs_wd, .hs_q
);

///////////////////////   SAVE STATES   //////////////////////////
// docs/SAVESTATES.md. The OSD's Save/Restore (status 101/102, held while
// the OSD shows them) start gx_savestate on clk_vid; it takes the CPUs,
// walks rtl/gx_ss_layout.svh through the board's channels, and moves the
// image to or from the selected slot in DDR3 (gx_ss_ddr), where
// Main_MiSTer keeps the four slots' files. Not while the sound CPU is in
// reset or the Pause button holds the 68020: neither CPU could be taken.
reg  [2:0] ss_sv_s = 0, ss_ld_s = 0;
reg        ss_save = 0, ss_load = 0;
always @(posedge clk_vid) begin
	ss_sv_s <= { ss_sv_s[1:0], status[101] };
	ss_ld_s <= { ss_ld_s[1:0], status[102] };
	// taken while paused too: the pause is lifted while the engine holds the
	// CPU (ss_busy, at the board's pause below), and is back when it lets go
	ss_save <= ss_sv_s[2:1] == 2'b01 && snd_run && !rst_vid;
	ss_load <= ss_ld_s[2:1] == 2'b01 && snd_run && !rst_vid;
end
wire [1:0] ss_slot = status[100:99];

gx_savestate u_ss (
	.clk(clk_vid), .rst(rst_vid),
	.save_req(ss_save), .load_req(ss_load), .set_id(mod_byte), .busy(ss_busy), .err(),
	.esc_busy(ss_esc_busy), .dma_busy(ss_dma_busy), .vpos(ss_vpos), .hpos(ss_hpos),
	.m_req(ss_m_req), .m_go(ss_m_go), .m_held(ss_m_held), .m_done(ss_m_done),
	.m_bidx(ss_m_bidx), .m_bwe(ss_m_bwe), .m_bd(ss_m_bd), .m_bq(ss_m_bq),
	.s_req(ss_s_req), .s_go(ss_s_go), .s_held(ss_s_held), .s_done(ss_s_done),
	.s_bidx(ss_s_bidx), .s_bwe(ss_s_bwe), .s_bd(ss_s_bd), .s_bq(ss_s_bq),
	.ss_snap, .ss_commit, .snd_freeze(ss_freeze),
	.ss_sel, .ss_en, .ss_addr, .ss_we, .ss_step, .ss_wd, .ss_rd(ss_rd_main | ss_rd_snd | ss_rd_k8),
	.mb_req(ss_mb_req), .mb_we(ss_mb_we), .mb_addr(ss_mb_addr), .mb_be(ss_mb_be), .mb_wd(ss_mb_wd),
	.mb_ack(ss_mb_ack), .mb_rd(ss_mb_rd),
	.sb_req(ss_sb_req), .sb_we(ss_sb_we), .sb_addr(ss_sb_addr), .sb_wd(ss_sb_wd), .sb_ack(ss_sb_ack), .sb_rd(ss_sb_rd),
	.sd_req(ss_sd_req), .sd_we(ss_sd_we), .sd_addr(ss_sd_addr), .sd_wd(ss_sd_wd), .sd_ack(ss_sd_ack), .sd_rd(ss_sd_rd),
	.sl_start, .sl_save, .sl_wv, .sl_wd, .sl_wready, .sl_end, .sl_words, .sl_idle,
	.sl_rv, .sl_rd, .sl_rtake
);

gx_ss_ddr u_ss_ddr (
	.clk(clk_vid), .rst(rst_vid), .slot(ss_slot), .active(ss_busy),
	.sl_start, .sl_save, .sl_wv, .sl_wd, .sl_wready, .sl_end, .sl_words, .sl_idle,
	.sl_rv, .sl_rd, .sl_rtake,
	.own(ss_own),
	.DDRAM_BUSY(DDRAM_BUSY), .DDRAM_BURSTCNT(ss_DDRAM_BURSTCNT), .DDRAM_ADDR(ss_DDRAM_ADDR),
	.DDRAM_DOUT(DDRAM_DOUT), .DDRAM_DOUT_READY(DDRAM_DOUT_READY), .DDRAM_RD(ss_DDRAM_RD),
	.DDRAM_DIN(ss_DDRAM_DIN), .DDRAM_BE(ss_DDRAM_BE), .DDRAM_WE(ss_DDRAM_WE)
);

///////////////////////   PROBES   ///////////////////////////////
// Instance F, 128 bits (scripts/read_issp.tcl decodes): counters of what the
// board is doing, cleared by source bit 0 and not by reset, so a rate can be
// taken after a clear.
`ifdef DEBUG_ISSP
wire [7:0] issp_src;
reg [15:0] c_frames = 0, c_access = 0, c_tile = 0, c_obj = 0;
reg [23:0] last_addr = 0;
reg        lvbl_d = 1;
always @(posedge clk_vid) begin
	lvbl_d <= vid_lvbl;
	if (issp_src[0]) begin
		c_frames <= 0; c_access <= 0; c_tile <= 0; c_obj <= 0;
	end else begin
		if (!vid_lvbl && lvbl_d) c_frames <= c_frames + 1'd1;
		if (dbg_access)          c_access <= c_access + 1'd1;
		if (tile_rom_ok)         c_tile   <= c_tile + 1'd1;
		if (obj_rom_ok)          c_obj    <= c_obj + 1'd1;
	end
	if (dbg_access) last_addr <= dbg_addr;
end
issp_probe #(.INSTANCE_ID("F"), .PROBE_W(128), .SOURCE_W(8)) u_issp (
	.clk(clk_vid),
	.probe({ dbg_esc, ioctl_download, vid_lvbl, unsupported, rst_vid, rom_loaded, pll_locked,
	         c_obj, c_tile, dbg_rom_misses, dbg_rom_hits, last_addr, c_access, c_frames }),
	.source(issp_src)
);
// Instance G, 64 bits: the 93C46 -- [2:0] state, [3] locked, [9:4] sweep,
// [31:16] word 0, [47:32] word 1, [63:48] word 63 (gx_eeprom93c46 dbg;
// read_issp.tcl's fields_G)
issp_probe #(.INSTANCE_ID("G"), .PROBE_W(64), .SOURCE_W(8)) u_issp_ee (
	.clk(clk_vid), .probe(dbg_ee), .source()
);
// Instance H, 64 bits: the interrupts -- [11:0] [23:12] [35:24] [47:36] acks
// at levels 1-4, [55:48] wrport1_1, [58:56] ipl_n, [59] int1, [60] int2,
// [61] irq3, [62] irq4, [63] iack (gx_main dbg_irq; read_issp.tcl's fields_H)
issp_probe #(.INSTANCE_ID("H"), .PROBE_W(64), .SOURCE_W(8)) u_issp_irq (
	.clk(clk_vid), .probe(dbg_irq), .source()
);
// Instance I, 96 bits: the ESC -- [5:0] state, [28:6] m_addr[23:1], [52:29]
// set, [61:53] entry e, [62] busy, [63] m_req, [71:64] completions, [79:72]
// the CPU's SR high byte, [95:80] count2 (gx_main dbg_esc_st; fields_I)
// Instance J, 64 bits: the sprite DMA -- [11:0] DMA starts, [23:12] vblanks,
// [35:24] vblanks with DMAEN set, [47:36] DMA starts with no ESC completion
// since the last, [59:48] DMA starts held for the ESC (gx_main dbg_obj; fields_J)
// [75:64] short lines (the sprite scan had not finished when the next
// line began), [87:76] short lines in the last whole frame, [95:88] sprite
// DMA starts while the ESC was busy (gx_esc), or within three lines of the 056734's last sprite RAM write
// Instance K, 64 bits: the ROM load -- [25:0] clk_sys cycles of the DDR3
// copy, [51:26] cycles of the index-0 download, [52] the download streamed
// bytes (the byte path ran), [53] the copy ran (fields_K)
// Instance L, 96 bits: what the game programs into the mixer -- [15:0]
// K055555 VINMIX, [31:16] VMIXON, [47:32] INPUT_ENABLES, [63:48] K054338
// alpha 1, [79:64] alpha 2, [95:80] control, [111:96] K056832 0x0a (fields_L)
// Instance M, 84 bits: the last granule the CPU's ROM cache fetched from
// SDRAM -- [63:0] the bytes, [83:64] its granule address in the packed
// image (fields_M). At a halt it is the fetch that fed the CPU.
// its source asks for a granule: [0] toggles to read, [31:12] the address
issp_probe #(.INSTANCE_ID("M"), .PROBE_W(84), .SOURCE_W(32)) u_issp_rom (
	.clk(clk_vid), .probe(dbg_rom), .source(peek_src)
);
// Instance N, 88 bits: four words of anything the CPU can read, at the
// address its source asks for -- [0] toggles the read, [31:9] the word
// address. The probe is { addr, done, word 0..3 } (fields_N). This is how a
// capture is taken from the board instead of from MAME (scripts/memdump.py).
issp_probe #(.INSTANCE_ID("N"), .PROBE_W(88), .SOURCE_W(32)) u_issp_mem (
	.clk(clk_vid), .probe(dbg_mem), .source(mem_src)
);
// Instance S, 116 bits: the sound board -- whether the 68000 is released
// (bit 115, formerly "selected", is 1), where it is, how many accesses it
// has made, its interrupts, and the K056800's six registers (fields_S).
issp_probe #(.INSTANCE_ID("S"), .PROBE_W(148), .SOURCE_W(8)) u_issp_snd (
	.clk(clk_vid), .probe({ snd_ovr, 1'b1, snd_run, k8_dbg, snd_dbg }), .source()
);
// Instance D, 64 bits: the TMS57002 (fields_D) -- whether a sample's
// program fits its 1000 clocks with SDRAM behind it
// source bit 0 restarts the DSP's longest-sample and overrun counts
issp_probe #(.INSTANCE_ID("D"), .PROBE_W(64), .SOURCE_W(8)) u_issp_dsp (
	.clk(clk_vid), .probe(dsp_dbg), .source(dsp_src)
);
issp_probe #(.INSTANCE_ID("L"), .PROBE_W(112), .SOURCE_W(8)) u_issp_mix (
	.clk(clk_vid), .probe(dbg_mix), .source()
);
issp_probe #(.INSTANCE_ID("K"), .PROBE_W(64), .SOURCE_W(8)) u_issp_ldr (
	.clk(clk_sys), .probe({ 10'd0, ldr_done, dl_seen_wr, dl_cycles, ldr_cycles }), .source()
);
// Instance O, 136 bits: the first tile each frame of a sprite with shadow
// code 1, from the scan to its data (gx_obj dbg_shd; read_issp.tcl's fields_O)
issp_probe #(.INSTANCE_ID("O"), .PROBE_W(136), .SOURCE_W(8)) u_issp_shd (
	.clk(clk_vid), .probe(dbg_shd), .source()
);
issp_probe #(.INSTANCE_ID("J"), .PROBE_W(96), .SOURCE_W(8)) u_issp_obj (
	.clk(clk_vid), .probe(dbg_obj), .source()
);
issp_probe #(.INSTANCE_ID("I"), .PROBE_W(96), .SOURCE_W(8)) u_issp_esc (
	.clk(clk_vid), .probe(dbg_esc_st), .source()
);
// Instance T, 204 bits: line time per frame (gx_video dbg_line; fields_T).
// Source bit 0 turns the blank-row skip off, to compare the same scene.
issp_probe #(.INSTANCE_ID("T"), .PROBE_W(204), .SOURCE_W(8)) u_issp_line (
	.clk(clk_vid), .probe(dbg_line), .source(line_src)
);
`endif
// KonamiGXT34_stp (DEBUG_ISSP_LINE): the line-time probe alone, as the Type
// 3/4 build has no room for the rest
`ifdef DEBUG_ISSP_LINE
// Instance B, 264 bits: the SDRAM's use per frame (gx_sdram_top dbg_bw; fields_B)
issp_probe #(.INSTANCE_ID("B"), .PROBE_W(264), .SOURCE_W(8)) u_issp_bw (
	.clk(clk_sys), .probe(dbg_bw), .source()
);
issp_probe #(.INSTANCE_ID("T"), .PROBE_W(204), .SOURCE_W(8)) u_issp_line (
	.clk(clk_vid), .probe(dbg_line), .source(line_src)
);
`ifdef GX_T1
// Instance P, 160 bits: the Type 1 terrain's last frame (gx_t1_psac4 dbg; fields_P)
issp_probe #(.INSTANCE_ID("P"), .PROBE_W(160), .SOURCE_W(8)) u_issp_t1 (
	.clk(clk_vid), .probe(t1_dbg), .source(t1_ctl)
);
// Instance R, 160 bits: the power-on test's sound handshake (fields_R), in
// units of 2^20 clk_vid (21.8 ms) since the core's reset. The 68000 sets
// snd_to_host 0 to 0xc0 as its self-test starts and writes its result to 1;
// the main CPU reads 0, then 1. First occurrences, and the main CPU's
// commands (host_to_snd writes).
reg  [35:0] hs_clk;
reg  [15:0] hs_t_c0, hs_t_s1, hs_t_h0, hs_t_h1, hs_t_hw, hs_t_hw_l;
reg  [ 7:0] hs_v_s1, hs_v_h1, hs_n_hw, hs_v_hw;
reg         hs_c0, hs_s1, hs_h0, hs_h1, hs_hw;
wire [15:0] hs_now = hs_clk[35:20];
always @(posedge clk_vid) begin
	if (rst_vid) begin
		hs_clk <= 36'd0; { hs_c0, hs_s1, hs_h0, hs_h1, hs_hw } <= 5'd0; hs_n_hw <= 8'd0;
		hs_t_c0 <= 16'd0; hs_t_s1 <= 16'd0; hs_t_h0 <= 16'd0; hs_t_h1 <= 16'd0; hs_t_hw <= 16'd0; hs_t_hw_l <= 16'd0;
		hs_v_s1 <= 8'd0; hs_v_h1 <= 8'd0; hs_v_hw <= 8'd0;
	end else begin
		hs_clk <= hs_clk + 36'd1;
		if (k8_wr && k8_addr == 3'd0 && k8_din == 8'hc0 && !hs_c0) begin hs_c0 <= 1'b1; hs_t_c0 <= hs_now; end
		if (k8_wr && k8_addr == 3'd1 && hs_c0 && !hs_s1) begin hs_s1 <= 1'b1; hs_t_s1 <= hs_now; hs_v_s1 <= k8_din; end
		if (snd_rd && snd_addr[2:0] == 3'd0 && !hs_h0) begin hs_h0 <= 1'b1; hs_t_h0 <= hs_now; end
		if (snd_rd && snd_addr[2:0] == 3'd1 && !hs_h1) begin hs_h1 <= 1'b1; hs_t_h1 <= hs_now; hs_v_h1 <= k8_dbg[9:2]; end
		if (snd_wr && snd_addr[2] == 1'b0) begin
			if (!hs_hw) begin hs_hw <= 1'b1; hs_t_hw <= hs_now; end
			hs_t_hw_l <= hs_now; hs_v_hw <= snd_dout;
			if (hs_n_hw != 8'hff) hs_n_hw <= hs_n_hw + 8'd1;
		end
	end
end
issp_probe #(.INSTANCE_ID("R"), .PROBE_W(160), .SOURCE_W(8)) u_issp_hs (
	.clk(clk_vid), .probe({ hs_now, hs_v_hw, hs_n_hw, hs_t_hw_l, hs_t_hw, hs_v_h1, hs_t_h1, hs_t_h0, hs_v_s1, hs_t_s1, hs_t_c0 }), .source()
);
`else
assign t1_ctl = 8'd0;
`endif
`else
assign t1_ctl = 8'd0;
`endif

///////////////////////   VIDEO   ////////////////////////////////

wire [23:0] rgb_x;
`ifdef GX_T34
`define GX_NO_GUNS
`endif
`ifdef GX_T1
`define GX_NO_GUNS
`endif
`ifdef GX_NO_GUNS
// no gun sets on these boards: not built, for room
assign gun_h = 32'd0; assign gun_v = 32'd0; assign gun_trig = 2'b00; assign rgb_x = rgb;
`else
gx_guns u_guns (
	.clk(clk_vid), .rst(rst_vid), .joy0(joystick_0), .joy1(joystick_1),
	.ana0(stick_0), .ana1(stick_1), .mouse(ps2_mouse),
	.mode0(status[70:69]), .mode1(status[72:71]), .ms_who(status[74:73]),
	.yrev(orient_fy), .gun_h, .gun_v, .trig(gun_trig),
	.show(guns & status[68]), .pxl_cen, .lhbl(vid_lhbl), .lvbl(vid_lvbl),
	.vis_w(vis_w[8:0]),
	.rgb_in(rgb), .rgb_out(rgb_x)
);
`endif

// ---------------------------------------------------------- CRT Adjust
// rmonic79's CRT Adjust, glued as in Arcade-Psikyo_MiSTer
// (rtl/video/gx_crt_chain.sv says where GX differs). The OSD stores list
// indices: H-Position's 97 entries wrap at 97, V-Shift and H-Size are plain
// two's complement. H-Size is held at 0 while the scandoubler or its
// effects are on.
wire              crt_on      = status[75];
wire              crt_scale   = ~(forced_scandoubler | |status[46:44]);
wire        [6:0] crt_hpos_ix = status[82:76];
wire signed [8:0] crt_hoffset = crt_hpos_ix <= 7'd48 ? $signed({ 2'b00, crt_hpos_ix })
                                                     : $signed({ 2'b00, crt_hpos_ix }) - 9'sd97;

wire       crt_ce, crt_hs, crt_vs, crt_hb, crt_vb;
wire [7:0] crt_r, crt_g, crt_b;

`ifdef GX_T34
localparam CRT_LINE_AW = 11;       // a 768-pixel line (rtl/video/gx_crt_chain.sv)
`else
localparam CRT_LINE_AW = 10;
`endif
gx_crt_chain #(.LINE_AW(CRT_LINE_AW)) u_crt (
	.clk(clk_vid), .ce_pix(pxl_cen), .pxl_div,
	.active(crt_on), .scale_en(crt_scale),
	.hoffset(crt_hoffset), .voffset($signed(status[88:83])), .hsize($signed(status[93:89])),
	.r_in(rgb_x[23:16]), .g_in(rgb_x[15:8]), .b_in(rgb_x[7:0]),
	.hs_in(vid_hs), .vs_in(vid_vs), .hb_in(~vid_lhbl), .vb_in(~vid_lvbl),
	.ce_out(crt_ce), .r_out(crt_r), .g_out(crt_g), .b_out(crt_b),
	.hs_out(crt_hs), .vs_out(crt_vs), .hb_out(crt_hb), .vb_out(crt_vb)
);

// arcade_video's colour: the HDMI framebuffer's input; the analog output's
// in the Type 3/4 build after gx_t34_crt (below)
wire [7:0] av_r, av_g, av_b;
arcade_video #(.WIDTH(384), .DW(24), .GAMMA(1)) arcade_video
(
	.clk_video(clk_vid),
	.ce_pix(crt_ce),
	.RGB_in({ crt_r, crt_g, crt_b }),
	.HBlank(crt_hb),
	.VBlank(crt_vb),
	.HSync(crt_hs),
	.VSync(crt_vs),
	.CLK_VIDEO(CLK_VIDEO),
	.CE_PIXEL(CE_PIXEL),
	.VGA_R(av_r), .VGA_G(av_g), .VGA_B(av_b),
	.VGA_HS(VGA_HS), .VGA_VS(VGA_VS),
	.VGA_DE(VGA_DE),
	.VGA_SL(VGA_SL),
	.fx(status[46:44]),
	.forced_scandoubler(forced_scandoubler),
	.gamma_bus(gamma_bus)
);

// ---------------------------------------------------------- HDMI rotation
// screen_rotate_two taps the video output into DDR3 for the HPS
// framebuffer, which the scaler then reads turned or flipped; the analog
// output is untouched and keeps the native raster. This is a display
// option, not the game's own flip-screen bit (gx_tilemap flags that on
// `unsupported`, and no set has set it in anything run so far).
wire        rot_DDRAM_CLK, rot_DDRAM_WE, rot_DDRAM_RD;
wire  [7:0] rot_DDRAM_BURSTCNT, rot_DDRAM_BE;
wire [28:0] rot_DDRAM_ADDR;
wire [63:0] rot_DDRAM_DIN;

`ifdef GX_T34
wire        fb_DDRAM_WE, fb_DDRAM_RD, crt_DDRAM_WE, crt_DDRAM_RD;
wire  [7:0] fb_DDRAM_BURSTCNT, fb_DDRAM_BE, crt_DDRAM_BURSTCNT, crt_DDRAM_BE;
wire [28:0] fb_DDRAM_ADDR, crt_DDRAM_ADDR;
wire [63:0] fb_DDRAM_DIN, crt_DDRAM_DIN;
gx_t34_crt u_t34crt (
	.CLK_VIDEO(CLK_VIDEO),
	.CE_PIXEL(CE_PIXEL),
	.VGA_R(av_r), .VGA_G(av_g), .VGA_B(av_b),
	.VGA_VS(VGA_VS), .VGA_DE(VGA_DE),
	.vid_sub(vid_sub), .en_in(crt_hold), .mon_in(crt_mon),
	.R_OUT(VGA_R), .G_OUT(VGA_G), .B_OUT(VGA_B),
	.DDRAM_BUSY(DDRAM_BUSY | ldr_busy | ss_own), .other_we(fb_DDRAM_WE),
	.DDRAM_BURSTCNT(crt_DDRAM_BURSTCNT), .DDRAM_ADDR(crt_DDRAM_ADDR), .DDRAM_DIN(crt_DDRAM_DIN),
	.DDRAM_BE(crt_DDRAM_BE), .DDRAM_WE(crt_DDRAM_WE), .DDRAM_RD(crt_DDRAM_RD),
	.DDRAM_DOUT(DDRAM_DOUT), .DDRAM_DOUT_READY(DDRAM_DOUT_READY & ~ldr_busy & ~ss_own)
);
// the port: gx_t34_fb's writes, which do not wait, or gx_t34_crt's, which
// asks only on a clock without one
assign rot_DDRAM_WE       = fb_DDRAM_WE | crt_DDRAM_WE;
assign rot_DDRAM_RD       = crt_DDRAM_RD;
assign rot_DDRAM_BURSTCNT = fb_DDRAM_WE ? fb_DDRAM_BURSTCNT : crt_DDRAM_BURSTCNT;
assign rot_DDRAM_ADDR     = fb_DDRAM_WE ? fb_DDRAM_ADDR     : crt_DDRAM_ADDR;
assign rot_DDRAM_DIN      = fb_DDRAM_WE ? fb_DDRAM_DIN      : crt_DDRAM_DIN;
assign rot_DDRAM_BE       = fb_DDRAM_WE ? fb_DDRAM_BE       : crt_DDRAM_BE;
gx_t34_fb u_t34fb (
	.CLK_VIDEO(CLK_VIDEO),
	.CE_PIXEL(CE_PIXEL),
	.VGA_R(av_r), .VGA_G(av_g), .VGA_B(av_b),
	.VGA_VS(VGA_VS), .VGA_DE(VGA_DE),
	.vid_sub(vid_sub), .mode_in(scr_mode),
	.FB_EN(FB_EN), .FB_FORMAT(FB_FORMAT),
	.FB_WIDTH(FB_WIDTH), .FB_HEIGHT(FB_HEIGHT),
	.FB_BASE(FB_BASE), .FB_STRIDE(FB_STRIDE),
	.FB_VBL(FB_VBL),
	.DDRAM_CLK(rot_DDRAM_CLK),
	.DDRAM_BUSY(DDRAM_BUSY | ldr_busy | ss_own),
	.DDRAM_BURSTCNT(fb_DDRAM_BURSTCNT),
	.DDRAM_ADDR(fb_DDRAM_ADDR),
	.DDRAM_DIN(fb_DDRAM_DIN),
	.DDRAM_BE(fb_DDRAM_BE),
	.DDRAM_WE(fb_DDRAM_WE),
	.DDRAM_RD(fb_DDRAM_RD)
);
`elsif GX_T1
assign VGA_R = av_r; assign VGA_G = av_g; assign VGA_B = av_b;
assign FB_EN = 1'b0; assign FB_FORMAT = 5'd0; assign FB_WIDTH = 12'd0; assign FB_HEIGHT = 12'd0;
assign FB_BASE = 32'd0; assign FB_STRIDE = 14'd0;
assign rot_DDRAM_CLK      = clk_vid;
assign rot_DDRAM_BURSTCNT = t1_DDRAM_BURSTCNT;
assign rot_DDRAM_ADDR     = t1_DDRAM_ADDR;
assign rot_DDRAM_DIN      = t1_DDRAM_DIN;
assign rot_DDRAM_BE       = t1_DDRAM_BE;
assign rot_DDRAM_WE       = t1_DDRAM_WE;
assign rot_DDRAM_RD       = t1_DDRAM_RD;
`else
assign VGA_R = av_r; assign VGA_G = av_g; assign VGA_B = av_b;
screen_rotate_two u_rotate (
	.CLK_VIDEO(CLK_VIDEO),
	.CE_PIXEL(CE_PIXEL),
	.VGA_R(VGA_R), .VGA_G(VGA_G), .VGA_B(VGA_B),
	.VGA_HS(VGA_HS), .VGA_VS(VGA_VS), .VGA_DE(VGA_DE),

	.rotate_ccw(rotate_ccw),
	.no_rotate(~rotate_en),
	.flip(flip_180),
	.two_screen(1'b0),
	.video_rotated(),

	.FB_EN(FB_EN), .FB_FORMAT(FB_FORMAT),
	.FB_WIDTH(FB_WIDTH), .FB_HEIGHT(FB_HEIGHT),
	.FB_BASE(FB_BASE), .FB_STRIDE(FB_STRIDE),
	.FB_VBL(FB_VBL), .FB_LL(FB_LL),

	// held off the bus while the ROM loader or the save states have it
	.DDRAM_CLK(rot_DDRAM_CLK),
	.DDRAM_BUSY(DDRAM_BUSY | ldr_busy | ss_own),
	.DDRAM_BURSTCNT(rot_DDRAM_BURSTCNT),
	.DDRAM_ADDR(rot_DDRAM_ADDR),
	.DDRAM_DIN(rot_DDRAM_DIN),
	.DDRAM_BE(rot_DDRAM_BE),
	.DDRAM_WE(rot_DDRAM_WE),
	.DDRAM_RD(rot_DDRAM_RD)
);
`endif

assign DDRAM_CLK      = ldr_busy ? clk_sys            : rot_DDRAM_CLK;
// after the load the port is the rotator's, on its clock (clk_vid), except
// while gx_ss_ddr owns it (the same clock)
assign DDRAM_BURSTCNT = ldr_busy ? ldr_DDRAM_BURSTCNT : ss_own ? ss_DDRAM_BURSTCNT : rot_DDRAM_BURSTCNT;
assign DDRAM_ADDR     = ldr_busy ? ldr_DDRAM_ADDR     : ss_own ? ss_DDRAM_ADDR     : rot_DDRAM_ADDR;
assign DDRAM_DIN      = ldr_busy ? ldr_DDRAM_DIN      : ss_own ? ss_DDRAM_DIN      : rot_DDRAM_DIN;
assign DDRAM_BE       = ldr_busy ? ldr_DDRAM_BE       : ss_own ? ss_DDRAM_BE       : rot_DDRAM_BE;
assign DDRAM_WE       = ldr_busy ? ldr_DDRAM_WE       : ss_own ? ss_DDRAM_WE       : rot_DDRAM_WE;
assign DDRAM_RD       = ldr_busy ? ldr_DDRAM_RD       : ss_own ? ss_DDRAM_RD       : rot_DDRAM_RD;

endmodule
