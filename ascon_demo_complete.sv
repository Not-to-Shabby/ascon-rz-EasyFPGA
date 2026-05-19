`include "config.sv"

// ============================================================
// ASCON Demo - Arcade Attract Mode + Interactive Mode
// Auto-cycles all states every 5s; any key = interactive mode
// ============================================================
module ascon_demo_complete(
    input  clk,
    input  ps2_clk, input ps2_data,
    output hsync, output vsync,
    output [2:0] rgb,
    input  up, down, left, right,
    input  reset_n
);

// ---- Timing constants ----
localparam CLOCK_HZ      = 50_000_000;
localparam FIVE_SEC      = 28'd250_000_000; // 5s at 50MHz
localparam HALF_SEC      = 25'd25_000_000;  // 0.5s per typed char
localparam TWO_SEC       = 27'd100_000_000; // 2s

// ---- State encoding ----
localparam ST_SPLASH    = 4'd0;
localparam ST_SELECT    = 4'd1;
localparam ST_INPUT_E   = 4'd2;
localparam ST_INPUT_H   = 4'd3;
localparam ST_SEQ_START = 4'd4;
localparam ST_SEQ_KEY   = 4'd5;
localparam ST_SEQ_NON   = 4'd6;
localparam ST_SEQ_MSG   = 4'd7;
localparam ST_SEQ_TAG   = 4'd8;
localparam ST_DONE      = 4'd9;

// ---- PS/2 Keyboard ----
wire [7:0] scan_code;
wire       scan_valid;
ps2_keyboard ps2_inst(
    .clk(clk), .reset(rst_core),
    .ps2_clk(ps2_clk), .ps2_data(ps2_data),
    .scan_code(scan_code), .valid(scan_valid)
);

// ---- State registers ----
reg [3:0]  state       = ST_SPLASH;
reg [3:0]  seq_cnt     = 0;
reg [2:0]  char_cnt    = 0;
reg [63:0] plaintext   = 0;
reg [63:0] ciphertext  = 0;
reg [255:0] auth_tag   = 0;
reg [15:0] bench_cycles = 0;
reg         is_encrypt = 1;

// ---- Arcade / interactive mode ----
reg        auto_mode   = 1;  // 1 = auto attract, 0 = interactive

// ---- 32-bit Galois LFSR for pseudo-random plaintext ----
// Runs at 50MHz continuously; sampled when auto-typing each character
reg [31:0] lfsr = 32'hACE1_CAFE;
always @(posedge clk)
    lfsr <= {lfsr[30:0], lfsr[31] ^ lfsr[21] ^ lfsr[1] ^ lfsr[0]};

// Map a 4-bit nibble to printable hex ASCII (0-9, a-f)
function [7:0] nibble_char;
    input [3:0] n;
    nibble_char = (n < 10) ? (8'h30 + n) : (8'h61 + (n - 10));
endfunction

// ---- Demo attract timers ----
reg [27:0] attract_timer = 0;   // general 5s countdown
reg [24:0] char_timer    = 0;   // 0.5s per auto-typed char

// ---- Key & Nonce ----
localparam [127:0] KEY   = 128'h0001020304050607_08090A0B0C0D0E0F;
localparam [127:0] NONCE = 128'hDEADBEEFCAFEBABE_0102030405060708;

// ---- ASCON Core signals ----
reg  [31:0] core_key;
reg         core_key_valid;
wire        core_key_ready;
reg  [31:0] core_bdi;
reg  [3:0]  core_bdi_valid;
wire        core_bdi_ready;
data_t      core_bdi_type;
reg         core_bdi_eot, core_bdi_eoi;
mode_t      core_mode;
wire [31:0] core_bdo;
wire        core_bdo_valid;
reg         core_bdo_ready;
data_t      core_bdo_type;
wire        core_bdo_eot;
reg         core_bdo_eoo;
wire        core_auth, core_auth_valid;

// ---- Power-on reset for ASCON core ----
// Cyclone IV registers power up as 0. The ASCON FSM RST_VALUE=IDLE(5'd1)
// only applies when rst goes HIGH. We must pulse rst=1 at startup so the
// core FSM enters IDLE; otherwise it is stuck in INVALID(5'd0) forever.
reg [3:0] por_cnt = 4'd0;
always @(posedge clk)
    if (!por_cnt[3]) por_cnt <= por_cnt + 1;
wire rst_core = !por_cnt[3]; // high for first 8 clock cycles, then 0

ascon_core ascon_inst(
    .clk(clk), .rst(rst_core),  // rst_core pulses high 8 cycles at power-on
    .key(core_key), .key_valid(core_key_valid), .key_ready(core_key_ready),
    .bdi(core_bdi), .bdi_valid(core_bdi_valid), .bdi_ready(core_bdi_ready),
    .bdi_type(core_bdi_type), .bdi_eot(core_bdi_eot), .bdi_eoi(core_bdi_eoi),
    .mode(core_mode),
    .bdo(core_bdo), .bdo_valid(core_bdo_valid), .bdo_ready(core_bdo_ready),
    .bdo_type(core_bdo_type), .bdo_eot(core_bdo_eot), .bdo_eoo(core_bdo_eoo),
    .auth(core_auth), .auth_valid(core_auth_valid)
);

// ---- Combinational ASCON drive ----
always @(*) begin
    core_mode      = M_INVALID;
    core_key_valid = 1'b0;
    core_key       = 32'h0;
    core_bdi       = 32'h0;
    core_bdi_valid = 4'h0;
    core_bdi_type  = D_INVALID;
    core_bdi_eot   = 1'b0;
    core_bdi_eoi   = 1'b0;
    core_bdo_ready = 1'b1;
    core_bdo_eoo   = 1'b0;
    case (state)
        // ST_SEQ_START: assert mode AND key_valid so core goes to LD_KEY (not LD_NPUB)
        ST_SEQ_START: begin
            core_mode      = is_encrypt ? M_AEAD128_ENC : M_HASH256;
            core_key_valid = is_encrypt;
            core_key       = KEY[127:96];   // present word 0 (not consumed yet, just needed)
        end
        ST_SEQ_KEY: begin
            core_key_valid = 1'b1;
            case (seq_cnt[1:0])
                2'd0: core_key = KEY[127:96];
                2'd1: core_key = KEY[95:64];
                2'd2: core_key = KEY[63:32];
                2'd3: core_key = KEY[31:0];
            endcase
        end
        ST_SEQ_NON: begin
            core_bdi_type  = D_NONCE;
            core_bdi_valid = 4'hf;
            case (seq_cnt[1:0])
                2'd0: core_bdi = NONCE[127:96];
                2'd1: core_bdi = NONCE[95:64];
                2'd2: core_bdi = NONCE[63:32];
                2'd3: core_bdi = NONCE[31:0];
            endcase
        end
        ST_SEQ_MSG: begin
            core_bdi_type  = D_MSG;
            core_bdi_valid = 4'hf;
            core_bdi_eot   = (seq_cnt[0] == 1'b1);
            core_bdi_eoi   = (seq_cnt[0] == 1'b1);
            core_bdi       = seq_cnt[0] ? plaintext[31:0] : plaintext[63:32];
        end
        ST_SEQ_TAG: core_bdo_eoo = is_encrypt ? (seq_cnt == 4'd3) : (seq_cnt == 4'd7);
        default: ;
    endcase
end

// ---- Scan code to ASCII ----
function [7:0] sc_to_ascii;
    input [7:0] sc;
    begin
        case (sc)
            8'h1C: sc_to_ascii="a"; 8'h32: sc_to_ascii="b";
            8'h21: sc_to_ascii="c"; 8'h23: sc_to_ascii="d";
            8'h24: sc_to_ascii="e"; 8'h2B: sc_to_ascii="f";
            8'h34: sc_to_ascii="g"; 8'h33: sc_to_ascii="h";
            8'h43: sc_to_ascii="i"; 8'h3B: sc_to_ascii="j";
            8'h42: sc_to_ascii="k"; 8'h4B: sc_to_ascii="l";
            8'h3A: sc_to_ascii="m"; 8'h31: sc_to_ascii="n";
            8'h44: sc_to_ascii="o"; 8'h4D: sc_to_ascii="p";
            8'h15: sc_to_ascii="q"; 8'h2D: sc_to_ascii="r";
            8'h1B: sc_to_ascii="s"; 8'h2C: sc_to_ascii="t";
            8'h3C: sc_to_ascii="u"; 8'h2A: sc_to_ascii="v";
            8'h1D: sc_to_ascii="w"; 8'h22: sc_to_ascii="x";
            8'h35: sc_to_ascii="y"; 8'h1A: sc_to_ascii="z";
            8'h45: sc_to_ascii="0"; 8'h16: sc_to_ascii="1";
            8'h1E: sc_to_ascii="2"; 8'h26: sc_to_ascii="3";
            8'h25: sc_to_ascii="4"; 8'h2E: sc_to_ascii="5";
            8'h36: sc_to_ascii="6"; 8'h3D: sc_to_ascii="7";
            8'h3E: sc_to_ascii="8"; 8'h46: sc_to_ascii="9";
            default: sc_to_ascii="?";
        endcase
    end
endfunction

// char_timer tick (0.5s per char)
wire char_tick = (char_timer == 25'd24_999_999);
// attract_timer tick (5s)
wire attract_tick = (attract_timer == 28'd249_999_999);

// ---- Main FSM ----
always @(posedge clk) begin
    // Timers always count
    char_timer    <= char_timer + 1;
    attract_timer <= attract_timer + 1;

    // Benchmark counter
    if (state == ST_SEQ_START) bench_cycles <= 0;
    else if (state >= ST_SEQ_KEY && state <= ST_SEQ_TAG) bench_cycles <= bench_cycles + 1;

    case (state)
        // --------------------------------------------------
        ST_SPLASH: begin
            // Any key → interactive mode → SELECT
            if (scan_valid) begin
                auto_mode <= 1'b0;
                state     <= ST_SELECT;
                attract_timer <= 0;
            end else if (attract_tick) begin
                // Auto advance after 5s
                attract_timer <= 0;
                state <= ST_SELECT;
            end
        end

        // --------------------------------------------------
        ST_SELECT: begin
            if (scan_valid) begin
                auto_mode <= 1'b0;
                // Interactive: E or H selection
                if (scan_code == 8'h24) begin // E
                    is_encrypt<=1; char_cnt<=0; plaintext<=0;
                    state<=ST_INPUT_E; attract_timer<=0; char_timer<=0;
                end else if (scan_code == 8'h33) begin // H
                    is_encrypt<=0; char_cnt<=0; plaintext<=0;
                    state<=ST_INPUT_H; attract_timer<=0; char_timer<=0;
                end
            end else if (attract_tick) begin
                // Auto: alternate between E and H each loop
                is_encrypt  <= ~is_encrypt;
                char_cnt    <= 0;
                plaintext   <= 0;
                attract_timer <= 0;
                char_timer    <= 0;
                state <= (~is_encrypt) ? ST_INPUT_E : ST_INPUT_H;
            end
        end

        // --------------------------------------------------
        ST_INPUT_E, ST_INPUT_H: begin
            if (!auto_mode) begin
                // Interactive typing
                if (scan_valid && char_cnt < 8) begin
                    plaintext <= {plaintext[55:0], sc_to_ascii(scan_code)};
                    char_cnt  <= char_cnt + 1;
                    if (char_cnt == 3'd7) state <= ST_SEQ_START;
                end
            end else begin
                // Auto typing: one LFSR-nibble hex char every 0.5s
                if (char_tick) begin
                    char_timer <= 0;
                    if (char_cnt < 8) begin
                        // sample 4 bits from LFSR → hex char (0-9 / a-f)
                        plaintext <= {plaintext[55:0], nibble_char(lfsr[3:0])};
                        char_cnt  <= char_cnt + 1;
                        if (char_cnt == 3'd7) begin
                            state         <= ST_SEQ_START;
                            attract_timer <= 0;
                        end
                    end
                end
            end
        end

        // ST_SEQ_START: assert mode for one cycle so core captures it from IDLE
        // core sees key_valid=1 → goes to LD_KEY on next cycle
        ST_SEQ_START: begin
            seq_cnt <= 0;
            state   <= is_encrypt ? ST_SEQ_KEY : ST_SEQ_MSG;
        end

        ST_SEQ_KEY: begin
            // key_ready=1 only when core is in LD_KEY state
            if (core_key_ready) begin
                seq_cnt <= seq_cnt + 1;
                if (seq_cnt == 4'd3) begin
                    seq_cnt <= 0;
                    state   <= ST_SEQ_NON;
                end
            end
        end

        ST_SEQ_NON: begin
            if (core_bdi_ready) begin
                seq_cnt <= seq_cnt + 1;
                if (seq_cnt == 4'd3) begin seq_cnt<=0; state<=ST_SEQ_MSG; end
            end
        end

        ST_SEQ_MSG: begin
            if (core_bdi_ready) begin
                if (core_bdo_valid && core_bdo_type == D_MSG) begin
                    if (seq_cnt[0]==0) ciphertext[63:32] <= core_bdo;
                    else               ciphertext[31:0]  <= core_bdo;
                end
                seq_cnt <= seq_cnt + 1;
                if (seq_cnt == 4'd1) begin seq_cnt<=0; state<=ST_SEQ_TAG; end
            end
        end

        ST_SEQ_TAG: begin
            if (core_bdo_valid && (core_bdo_type == D_TAG || core_bdo_type == D_HASH)) begin
                case (seq_cnt[2:0])
                    3'd0: auth_tag[255:224] <= core_bdo;
                    3'd1: auth_tag[223:192] <= core_bdo;
                    3'd2: auth_tag[191:160] <= core_bdo;
                    3'd3: auth_tag[159:128] <= core_bdo;
                    3'd4: auth_tag[127:96]  <= core_bdo;
                    3'd5: auth_tag[95:64]   <= core_bdo;
                    3'd6: auth_tag[63:32]   <= core_bdo;
                    3'd7: auth_tag[31:0]    <= core_bdo;
                endcase
                seq_cnt <= seq_cnt + 1;
                if ((is_encrypt && seq_cnt == 4'd3) || (!is_encrypt && seq_cnt == 4'd7)) begin
                    state         <= ST_DONE;
                    attract_timer <= 0;
                end
            end
        end

        // --------------------------------------------------
        ST_DONE: begin
            if (scan_valid) begin
                auto_mode <= 1'b0;
                state     <= ST_SELECT;
                attract_timer <= 0;
            end else if (auto_mode && attract_tick) begin
                // Auto: after 5s on results, loop back to SELECT
                attract_timer <= 0;
                char_cnt      <= 0;
                plaintext     <= 0;
                state         <= ST_SELECT;
            end
        end
    endcase

    // Global: any key in auto mode → interactive (don't override state, just clear flag)
    if (scan_valid && auto_mode &&
        state != ST_SELECT && state != ST_SPLASH && state != ST_DONE) begin
        auto_mode <= 1'b0;
    end
end

// ---- VGA ----
vga_display_controller vga_inst(
    .clk(clk),
    .display_state(state),
    .auto_mode(auto_mode),
    .is_encrypt(is_encrypt),
    .plaintext(plaintext),
    .ciphertext(ciphertext),
    .auth_tag(auth_tag),
    .char_cnt(char_cnt),
    .bench_cycles(bench_cycles),
    .vga_hsync(hsync),
    .vga_vsync(vsync),
    .vga_rgb(rgb)
);

endmodule
