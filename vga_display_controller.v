// VGA Display Controller - ASCON Demo
// 640x480 @ 60Hz, font 8x8 scaled 2x = 16x16 per char, 40 cols x 30 rows
module vga_display_controller(
    input  clk,
    input  [3:0]   display_state,
    input          auto_mode,
    input          is_encrypt,
    input  [63:0]  plaintext,
    input  [63:0]  ciphertext,
    input  [255:0] auth_tag,
    input  [2:0]   char_cnt,
    input  [15:0]  bench_cycles,
    output vga_hsync, vga_vsync,
    output [2:0] vga_rgb
);

// ---- VGA Timing ----
reg pclk = 0;
always @(posedge clk) pclk <= ~pclk;

localparam H_SYNC=96, H_BACK=48, H_ACT=640, H_TOTAL=800;
localparam V_SYNC=2,  V_BACK=33, V_ACT=480, V_TOTAL=525;

reg [9:0] hc=0, vc=0;
always @(posedge pclk) begin
    if (hc==H_TOTAL-1) begin hc<=0; vc<=(vc==V_TOTAL-1)?0:vc+1; end
    else hc<=hc+1;
end

assign vga_hsync = (hc >= H_SYNC);
assign vga_vsync = (vc >= V_SYNC);

wire hact = (hc>=H_SYNC+H_BACK) && (hc<H_SYNC+H_BACK+H_ACT);
wire vact = (vc>=V_SYNC+V_BACK) && (vc<V_SYNC+V_BACK+V_ACT);
wire [9:0] px = hc-(H_SYNC+H_BACK);
wire [9:0] py = vc-(V_SYNC+V_BACK);

// ---- Character grid (16x16 per char, 40 cols x 30 rows) ----
wire [5:0] col  = px[9:4];
wire [4:0] row  = py[8:4];
wire [2:0] gx   = px[3:1];
wire [2:0] gy   = py[3:1];

// ---- Nibble to hex ASCII ----
function [7:0] nhex;
    input [3:0] n;
    nhex = (n<10) ? (8'h30+n) : (8'h41+(n-10));
endfunction

// ---- State constants matching top module ----
localparam ST_SPLASH=4'd0, ST_SELECT=4'd1, ST_INPUT_E=4'd2, ST_INPUT_H=4'd3;
localparam ST_SEQ_START=4'd4, ST_SEQ_KEY=4'd5, ST_SEQ_NON=4'd6;
localparam ST_SEQ_MSG=4'd7, ST_SEQ_TAG=4'd8, ST_DONE=4'd9;

// ---- Binary to BCD (16-bit) ----
function [19:0] bin2bcd16;
    input [15:0] bin;
    integer i;
    reg [35:0] tmp;
    begin
        tmp = {20'b0, bin};
        for (i = 0; i < 16; i = i + 1) begin
            if (tmp[19:16] >= 5) tmp[19:16] = tmp[19:16] + 3;
            if (tmp[23:20] >= 5) tmp[23:20] = tmp[23:20] + 3;
            if (tmp[27:24] >= 5) tmp[27:24] = tmp[27:24] + 3;
            if (tmp[31:28] >= 5) tmp[31:28] = tmp[31:28] + 3;
            if (tmp[35:32] >= 5) tmp[35:32] = tmp[35:32] + 3;
            tmp = tmp << 1;
        end
        bin2bcd16 = tmp[35:16];
    end
endfunction

// ---- Build text for each row ----
// Each row is a function that returns a character for a given column
function [7:0] get_char;
    input [5:0] c;  // column 0..39
    input [4:0] r;  // row    0..29
    input [3:0] st;
    input       enc;
    input [63:0]  pt, ct;
    input [255:0] tag;
    input [2:0]   nchr;
    input [15:0]  bench_cycles;
    reg [7:0] ch;
    reg [19:0] bcd;
    reg [19:0] bcd_ns;
    begin
        ch = " ";
        // ---- Row 0: Title bar ----
        if (r==0) begin
            case(c)
              13:ch="A"; 14:ch="S"; 15:ch="C"; 16:ch="O"; 17:ch="N";
              19:ch="D"; 20:ch="E"; 21:ch="M"; 22:ch="O";
              // Right side: AUTO or LIVE badge
              32:ch=(auto_mode?"A":"L");
              33:ch=(auto_mode?"U":"I");
              34:ch=(auto_mode?"T":"V");
              35:ch=(auto_mode?"O":"E");
            endcase
        end
        // ---- Row 1: Separator ----
        else if (r==1) begin
            if (c>=1 && c<=38) ch="-";
        end
        // ---- Content rows depend on state ----
        else begin
            case (st)
            ST_SPLASH: begin
                if (r==8) begin
                    case(c)
                      12:ch="A"; 13:ch="S"; 14:ch="C"; 15:ch="O"; 16:ch="N";
                      18:ch="L"; 19:ch="i"; 20:ch="g"; 21:ch="h"; 22:ch="t";
                      23:ch="w"; 24:ch="e"; 25:ch="i"; 26:ch="g"; 27:ch="h"; 28:ch="t";
                    endcase
                end else if (r==10) begin
                    case(c)
                      11:ch="C"; 12:ch="r"; 13:ch="y"; 14:ch="p"; 15:ch="t";
                      16:ch="o"; 18:ch="D"; 19:ch="e"; 20:ch="m"; 21:ch="o";
                    endcase
                end else if (r==14) begin
                    case(c)
                      10:ch="P"; 11:ch="r"; 12:ch="e"; 13:ch="s"; 14:ch="s";
                      16:ch="a"; 17:ch="n"; 18:ch="y"; 20:ch="k"; 21:ch="e"; 22:ch="y";
                      24:ch="t"; 25:ch="o"; 26:ch="s"; 27:ch="t"; 28:ch="a"; 29:ch="r"; 30:ch="t";
                    endcase
                end
            end

            ST_SELECT: begin
                if (r==4) begin
                    case(c)
                      13:ch="S"; 14:ch="e"; 15:ch="l"; 16:ch="e"; 17:ch="c";
                      18:ch="t"; 20:ch="M"; 21:ch="o"; 22:ch="d"; 23:ch="e";
                    endcase
                end else if (r==7) begin
                    case(c)
                      10:ch="["; 11:ch="E"; 12:ch="]"; 14:ch="E"; 15:ch="n";
                      16:ch="c"; 17:ch="r"; 18:ch="y"; 19:ch="p"; 20:ch="t";
                    endcase
                end else if (r==9) begin
                    case(c)
                      10:ch="["; 11:ch="H"; 12:ch="]"; 14:ch="H"; 15:ch="a";
                      16:ch="s"; 17:ch="h";
                    endcase
                end
            end

            ST_INPUT_E, ST_INPUT_H: begin
                if (r==3) begin
                    if (st==ST_INPUT_E) begin
                      case(c)
                        12:ch="E"; 13:ch="n"; 14:ch="c"; 15:ch="r"; 16:ch="y";
                        17:ch="p"; 18:ch="t"; 20:ch="M"; 21:ch="o"; 22:ch="d"; 23:ch="e";
                      endcase
                    end else begin
                      case(c)
                        14:ch="H"; 15:ch="a"; 16:ch="s"; 17:ch="h";
                        19:ch="M"; 20:ch="o"; 21:ch="d"; 22:ch="e";
                      endcase
                    end
                end else if (r==6) begin
                    // Show plaintext chars as typed
                    if (c>=10 && c<18) begin
                        if ((c-10) < {3'b0,nchr})
                            ch = pt[63 - (c-10)*8 -: 8];
                        else if ((c-10)=={3'b0,nchr})
                            ch = "_"; // cursor
                    end
                end else if (r==5) begin
                    case(c)
                      9:ch="I"; 10:ch="n"; 11:ch="p"; 12:ch="u"; 13:ch="t";
                      14:ch=":";
                    endcase
                end else if (r==9) begin
                    case(c)
                      8:ch="T"; 9:ch="y"; 10:ch="p"; 11:ch="e";
                      13:ch="8"; 15:ch="c"; 16:ch="h"; 17:ch="a"; 18:ch="r"; 19:ch="s";
                    endcase
                end
            end

            ST_SEQ_START, ST_SEQ_KEY: begin
                if (r==5) begin
                    case(c)
                      9:ch="L"; 10:ch="o"; 11:ch="a"; 12:ch="d"; 13:ch="i";
                      14:ch="n"; 15:ch="g"; 17:ch="K"; 18:ch="e"; 19:ch="y";
                      20:ch="."; 21:ch="."; 22:ch=".";
                    endcase
                end
            end

            ST_SEQ_NON: begin
                if (r==5) begin
                    case(c)
                      9:ch="L"; 10:ch="o"; 11:ch="a"; 12:ch="d"; 13:ch="i";
                      14:ch="n"; 15:ch="g"; 17:ch="N"; 18:ch="o"; 19:ch="n";
                      20:ch="c"; 21:ch="e"; 22:ch="."; 23:ch="."; 24:ch=".";
                    endcase
                end
            end

            ST_SEQ_MSG: begin
                if (r==5) begin
                    case(c)
                      7:ch="A"; 8:ch="b"; 9:ch="s"; 10:ch="o"; 11:ch="r";
                      12:ch="b"; 14:ch="P"; 15:ch="l"; 16:ch="a"; 17:ch="i";
                      18:ch="n"; 19:ch="t"; 20:ch="e"; 21:ch="x"; 22:ch="t";
                      23:ch="."; 24:ch="."; 25:ch=".";
                    endcase
                end
            end

            ST_SEQ_TAG: begin
                if (r==5) begin
                    case(c)
                      7:ch="E"; 8:ch="x"; 9:ch="t"; 10:ch="r"; 11:ch="a";
                      12:ch="c"; 13:ch="t"; 14:ch="i"; 15:ch="n"; 16:ch="g";
                      18:ch="T"; 19:ch="a"; 20:ch="g"; 21:ch="."; 22:ch="."; 23:ch=".";
                    endcase
                end
            end

            ST_DONE: begin
                if (enc) begin
                    // Encrypt mode display
                    // Row 3: KEY first 64 bits:  0001020304050607
                    if (r==3) begin
                        case(c)
                          2:ch="K"; 3:ch="E"; 4:ch="Y"; 5:ch=":";
                          7:ch="0"; 8:ch="0"; 9:ch="0"; 10:ch="1";
                          11:ch="0"; 12:ch="2"; 13:ch="0"; 14:ch="3";
                          15:ch="0"; 16:ch="4"; 17:ch="0"; 18:ch="5";
                          19:ch="0"; 20:ch="6"; 21:ch="0"; 22:ch="7";
                        endcase
                    end
                    // Row 4: KEY last 64 bits:  08090A0B0C0D0E0F
                    else if (r==4) begin
                        case(c)
                          7:ch="0"; 8:ch="8"; 9:ch="0"; 10:ch="9";
                          11:ch="0"; 12:ch="A"; 13:ch="0"; 14:ch="B";
                          15:ch="0"; 16:ch="C"; 17:ch="0"; 18:ch="D";
                          19:ch="0"; 20:ch="E"; 21:ch="0"; 22:ch="F";
                        endcase
                    end
                    // Row 5: Plaintext
                    else if (r==5) begin
                        if (c==2) ch="P"; else if(c==3) ch="T"; else if(c==4) ch=":";
                        else if (c>=6 && c<22) begin
                            // Show plaintext as ASCII chars (8 chars)
                            if (c < 14) ch = pt[63-(c-6)*8 -: 8];
                        end
                    end
                    // Row 7: Ciphertext hex
                    else if (r==7) begin
                        if (c==2) ch="C"; else if(c==3) ch="T"; else if(c==4) ch=":";
                        else begin
                            if (c>=6 && c<=21) begin
                                ch = nhex(ct[63 - (c-6)*4 -: 4]);
                            end
                        end
                    end
                    // Row 9: TAG first 64 bits
                    else if (r==9) begin
                        if (c==2) ch="T"; else if(c==3) ch="A"; else if(c==4) ch="G"; else if(c==5) ch=":";
                        else begin
                            if (c>=7 && c<=22)
                                ch = nhex(tag[255-(c-7)*4 -: 4]);
                        end
                    end
                    // Row 10: TAG last 64 bits
                    else if (r==10) begin
                        if (c>=7 && c<=22)
                            ch = nhex(tag[191-(c-7)*4 -: 4]);
                    end
                    // Row 12: Benchmark Time
                    else if (r==12) begin
                        if (c==2) ch="T"; else if(c==3) ch="I"; else if(c==4) ch="M"; else if(c==5) ch="E"; else if(c==6) ch=":";
                        else if (c>=8 && c<=12) begin
                            bcd = bin2bcd16(bench_cycles);
                            ch = "0" + bcd[19 - (c-8)*4 -: 4];
                        end
                        else if (c==14) ch="C"; else if(c==15) ch="L"; else if(c==16) ch="K"; else if(c==17) ch="S";
                        else if (c==19) ch="("; 
                        else if (c==20) ch="0"; else if(c==21) ch=".";
                        else if (c>=22 && c<=26) begin
                            // bench_cycles * 20ns = ns. BCD of (cycles * 2) gives the exact 5 fractional digits.
                            bcd_ns = bin2bcd16(bench_cycles * 2);
                            ch = "0" + bcd_ns[19 - (c-22)*4 -: 4];
                        end
                        else if (c==28) ch="M"; else if(c==29) ch="S"; else if(c==30) ch=")";
                    end
                    // Row 14: prompt
                    else if (r==14) begin
                        case(c)
                          5:ch="["; 6:ch="a"; 7:ch="n"; 8:ch="y";
                          10:ch="k"; 11:ch="e"; 12:ch="y"; 13:ch="]";
                          15:ch="t"; 16:ch="o"; 18:ch="r"; 19:ch="e"; 20:ch="s"; 21:ch="e"; 22:ch="t";
                        endcase
                    end
                end else begin
                    // Hash mode display
                    // Row 3: Plaintext
                    if (r==3) begin
                        if (c==2) ch="P"; else if(c==3) ch="T"; else if(c==4) ch=":";
                        else if (c>=6 && c<22) begin
                            if (c < 14) ch = pt[63-(c-6)*8 -: 8];
                        end
                    end
                    // Row 5: HASH label
                    else if (r==5) begin
                        if (c==2) ch="H"; else if(c==3) ch="A"; else if(c==4) ch="S"; else if(c==5) ch="H"; else if(c==6) ch=":";
                    end
                    // Row 6: HASH [255:192]
                    else if (r==6) begin
                        if (c>=7 && c<=22) ch = nhex(tag[255-(c-7)*4 -: 4]);
                    end
                    // Row 7: HASH [191:128]
                    else if (r==7) begin
                        if (c>=7 && c<=22) ch = nhex(tag[191-(c-7)*4 -: 4]);
                    end
                    // Row 8: HASH [127:64]
                    else if (r==8) begin
                        if (c>=7 && c<=22) ch = nhex(tag[127-(c-7)*4 -: 4]);
                    end
                    // Row 9: HASH [63:0]
                    else if (r==9) begin
                        if (c>=7 && c<=22) ch = nhex(tag[63-(c-7)*4 -: 4]);
                    end
                    // Row 11: Benchmark Time
                    else if (r==11) begin
                        if (c==2) ch="T"; else if(c==3) ch="I"; else if(c==4) ch="M"; else if(c==5) ch="E"; else if(c==6) ch=":";
                        else if (c>=8 && c<=12) begin
                            bcd = bin2bcd16(bench_cycles);
                            ch = "0" + bcd[19 - (c-8)*4 -: 4];
                        end
                        else if (c==14) ch="C"; else if(c==15) ch="L"; else if(c==16) ch="K"; else if(c==17) ch="S";
                        else if (c==19) ch="("; 
                        else if (c==20) ch="0"; else if(c==21) ch=".";
                        else if (c>=22 && c<=26) begin
                            bcd_ns = bin2bcd16(bench_cycles * 2);
                            ch = "0" + bcd_ns[19 - (c-22)*4 -: 4];
                        end
                        else if (c==28) ch="M"; else if(c==29) ch="S"; else if(c==30) ch=")";
                    end
                    // Row 13: prompt
                    else if (r==13) begin
                        case(c)
                          5:ch="["; 6:ch="a"; 7:ch="n"; 8:ch="y";
                          10:ch="k"; 11:ch="e"; 12:ch="y"; 13:ch="]";
                          15:ch="t"; 16:ch="o"; 18:ch="r"; 19:ch="e"; 20:ch="s"; 21:ch="e"; 22:ch="t";
                        endcase
                    end
                end
            end
            endcase
        end
        get_char = ch;
    end
endfunction

// ---- Font ROM: verified IBM PC 8x8 bitmap glyphs ----
// Stored as {row0, row1, row2, row3, row4, row5, row6, row7}
function [7:0] font8;
    input [7:0] ch;
    input [2:0] r;
    reg [63:0] g;
    begin
        case(ch)
            "A":g=64'h183C66667E666600;
            "B":g=64'h7C66667C66667C00;
            "C":g=64'h3C66606060663C00;
            "D":g=64'h786C6666666C7800;
            "E":g=64'h7E60607C60607E00;
            "F":g=64'h7E60607C60606000;
            "G":g=64'h3C66606E66663C00;
            "H":g=64'h6666667E66666600;
            "I":g=64'h3C18181818183C00;
            "J":g=64'h1E0C0C0C0C6C3800;
            "K":g=64'h666C7870786C6600;
            "L":g=64'h6060606060607E00;
            "M":g=64'h6377_7F6B_6363_6300;
            "N":g=64'h6676_7E6E_6666_6600;
            "O":g=64'h3C66_6666_6666_3C00;
            "P":g=64'h7C66_667C_6060_6000;
            "Q":g=64'h3C66_6666_6E3C_0600;
            "R":g=64'h7C66_667C_6C66_6600;
            "S":g=64'h3C66_603C_0666_3C00;
            "T":g=64'h7E18_1818_1818_1800;
            "U":g=64'h6666_6666_6666_3C00;
            "V":g=64'h6666_6666_663C_1800;
            "W":g=64'h6363_636B_7F77_6300;
            "X":g=64'h6666_3C18_3C66_6600;
            "Y":g=64'h6666_663C_1818_1800;
            "Z":g=64'h7E06_0C18_3060_7E00;
            "a":g=64'h0000_3C06_3E66_3E00;
            "b":g=64'h6060_7C66_6666_7C00;
            "c":g=64'h0000_3C60_6060_3C00;
            "d":g=64'h0606_3E66_6666_3E00;
            "e":g=64'h0000_3C66_7E60_3C00;
            "f":g=64'h1C30_307C_3030_3000;
            "g":g=64'h0000_3E66_663E_063C;
            "h":g=64'h6060_7C66_6666_6600;
            "i":g=64'h1800_3818_1818_3C00;
            "j":g=64'h0600_0606_0666_663C;
            "k":g=64'h6060_666C_786C_6600;
            "l":g=64'h3818_1818_1818_3C00;
            "m":g=64'h0000_667F_7F6B_6300;
            "n":g=64'h0000_7C66_6666_6600;
            "o":g=64'h0000_3C66_6666_3C00;
            "p":g=64'h0000_7C66_667C_6060;
            "q":g=64'h0000_3E66_663E_0606;
            "r":g=64'h0000_6C76_6060_6000;
            "s":g=64'h0000_3C60_3C06_7C00;
            "t":g=64'h3030_7C30_3030_1C00;
            "u":g=64'h0000_6666_6666_3E00;
            "v":g=64'h0000_6666_663C_1800;
            "w":g=64'h0000_636B_7F3E_3600;
            "x":g=64'h0000_663C_183C_6600;
            "y":g=64'h0000_6666_663E_063C;
            "z":g=64'h0000_7E0C_1830_7E00;
            "0":g=64'h3C66_6E76_6666_3C00;
            "1":g=64'h1838_1818_1818_7E00;
            "2":g=64'h3C66_060C_1830_7E00;
            "3":g=64'h3C66_061C_0666_3C00;
            "4":g=64'h061E_3666_7E06_0600;
            "5":g=64'h7E60_7C06_0666_3C00;
            "6":g=64'h1C30_607C_6666_3C00;
            "7":g=64'h7E06_060C_1830_3000;
            "8":g=64'h3C66_663C_6666_3C00;
            "9":g=64'h3C66_663E_0606_3C00;
            "!":g=64'h1818_1818_1800_1800;
            "=":g=64'h0000_7E00_007E_0000;
            "-":g=64'h0000_0000_7E00_0000;
            ":":g=64'h0018_1800_1818_0000;
            "[":g=64'h3C30_3030_3030_3C00;
            "]":g=64'h3C0C_0C0C_0C0C_3C00;
            ".":g=64'h0000_0000_0018_1800;
            "_":g=64'h0000_0000_0000_7E00;
            default:g=64'h0;
        endcase
        case(r)
            0:font8=g[63:56]; 1:font8=g[55:48]; 2:font8=g[47:40];
            3:font8=g[39:32]; 4:font8=g[31:24]; 5:font8=g[23:16];
            6:font8=g[15:8];  7:font8=g[7:0];
        endcase
    end
endfunction

// ---- Render ----
wire [7:0] disp_ch = get_char(col, row, display_state, is_encrypt,
                           plaintext, ciphertext, auth_tag, char_cnt, bench_cycles);
wire [7:0] bits = font8(disp_ch, gy);
wire pixel = bits[7 - gx];

// Colors: title=white, separator=cyan, content=green
wire is_title = (row == 0);
wire is_sep   = (row == 1);
wire [2:0] color = is_title ? 3'b111 : is_sep ? 3'b011 : 3'b010;

assign vga_rgb = (hact && vact && pixel) ? color : 3'b000;

endmodule
