// =============================================================================
// adxl345_model.v - behavioural Analog Devices ADXL345 accelerometer (I2C) for
// simulation (Dec 2026). Streams a stored vibration waveform.
//
// I2C address ADDR (default 0x53). 8-bit registers with auto-increment.
//   0x00 DEVID = 0xE5, 0x2C BW_RATE, 0x2D POWER_CTL, 0x31 DATA_FORMAT, 0x38 FIFO_CTL
//   0x30 INT_SOURCE = 0x80 (DATA_READY always set)
//   0x32..0x37 DATAX0..DATAZ1 (little endian)   0x39 FIFO_STATUS = 16 entries
// Waveform: plusarg +adxl_wave=<file> (hex text, one 16-bit two's-complement
// x sample per line, up to MAX_SAMPLES). Every time the master sets the register
// pointer to 0x32 (DATAX0), the next sample is latched into DATAX (y = 0,
// z = +256 = 1 g in full resolution) - i.e. the model delivers one new sample
// per read, independent of simulated time (deterministic windows). The
// sequence wraps at the end of the file. Without a file x is a 64-sample
// triangle wave. samples_served counts the samples delivered.
// =============================================================================
`timescale 1ns/1ps
module adxl345_model #(
    parameter [6:0] ADDR        = 7'h53,
    parameter       MAX_SAMPLES = 16384
) (
    input  wire clk,
    input  wire rst_n,
    input  wire scl,
    input  wire sda,
    output wire sda_low
);
    wire start_o, stop_o, wr_o, rd_req;
    wire [7:0] wr_data, wr_index;
    reg  [7:0] regs [0:63];
    reg  [5:0] ptr;
    reg [15:0] wave [0:MAX_SAMPLES-1];
    integer    nwave, pos, i, samples_served, fd, rc;
    reg [15:0] v;
    reg [8*1024-1:0] fname;   // long absolute paths

    initial begin
        nwave = 0;
        if ($value$plusargs("adxl_wave=%s", fname)) begin
            fd = $fopen(fname, "r");
            if (fd == 0) $display("[ADXL345] cannot open %0s", fname);
            else begin
                rc = $fscanf(fd, "%h", v);
                while (rc == 1 && nwave < MAX_SAMPLES) begin
                    wave[nwave] = v; nwave = nwave + 1;
                    rc = $fscanf(fd, "%h", v);
                end
                $fclose(fd);
            end
            $display("[ADXL345] %0d waveform samples from %0s", nwave, fname);
        end
        if (nwave == 0) begin
            for (i = 0; i < 64; i = i + 1) wave[i] = (i < 32) ? (i * 16 - 256) : ((63 - i) * 16 - 256);
            nwave = 64;
        end
    end

    wire [7:0] rd_data = regs[ptr];
    nrv_i2c_slave_core #(.ADDR(ADDR)) u_core (
        .clk(clk), .rst_n(rst_n), .scl(scl), .sda(sda), .sda_low(sda_low),
        .start_o(start_o), .stop_o(stop_o), .wr_o(wr_o), .wr_data(wr_data), .wr_index(wr_index),
        .rd_req(rd_req), .rd_data(rd_data));

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (i = 0; i < 64; i = i + 1) regs[i] <= 8'h00;
            regs[8'h00] <= 8'hE5; regs[8'h2C] <= 8'h0A; regs[8'h30] <= 8'h80; regs[8'h39] <= 8'h10;
            ptr <= 6'd0; pos = 0; samples_served = 0;
        end else begin
            if (rd_req) ptr <= ptr + 6'd1;
            if (wr_o) begin
                if (wr_index == 8'd0) begin
                    ptr <= wr_data[5:0];
                    if (wr_data[5:0] == 6'h32) begin          // pointer -> DATAX0: next sample
                        regs[8'h32] <= wave[pos][7:0];  regs[8'h33] <= wave[pos][15:8];
                        regs[8'h34] <= 8'h00;           regs[8'h35] <= 8'h00;
                        regs[8'h36] <= 8'h00;           regs[8'h37] <= 8'h01;   // z = 256
                        pos = (pos + 1 == nwave) ? 0 : pos + 1;
                        samples_served = samples_served + 1;
                    end
                end else begin
                    case (ptr)   // writable registers only
                        6'h1E, 6'h1F, 6'h20, 6'h21, 6'h22, 6'h23, 6'h24, 6'h25, 6'h26, 6'h27,
                        6'h28, 6'h29, 6'h2A, 6'h2C, 6'h2D, 6'h2E, 6'h2F, 6'h31, 6'h38:
                            regs[ptr] <= wr_data;
                        default: ;
                    endcase
                    ptr <= ptr + 6'd1;
                end
            end
        end
    end
endmodule
