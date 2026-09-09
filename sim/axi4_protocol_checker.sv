// axi4_protocol_checker.sv
// AXI4 Protocol Checker for Simulation
module axi4_protocol_checker #(
    parameter ID_WIDTH = 4,
    parameter string NAME = "AXI_CHK"
) (
    input logic clk, rst_n,
    // AW
    input logic [ID_WIDTH-1:0] AWID, input logic [31:0] AWADDR, input logic [7:0] AWLEN,
    input logic AWVALID, input logic AWREADY,
    // W
    input logic [31:0] WDATA, input logic [3:0] WSTRB, input logic WLAST,
    input logic WVALID, input logic WREADY,
    // B
    input logic [ID_WIDTH-1:0] BID, input logic [1:0] BRESP,
    input logic BVALID, input logic BREADY,
    // AR
    input logic [ID_WIDTH-1:0] ARID, input logic [31:0] ARADDR, input logic [7:0] ARLEN,
    input logic ARVALID, input logic ARREADY,
    // R
    input logic [ID_WIDTH-1:0] RID, input logic [31:0] RDATA, input logic [1:0] RRESP,
    input logic RLAST, input logic RVALID, input logic RREADY
);

    // 1. VALID stability: once AWVALID/WVALID/ARVALID asserted, must stay until READY
    property p_valid_stability(valid, ready);
        @(posedge clk) disable iff (!rst_n)
        valid && !ready |=> valid;
    endproperty
    assert property (p_valid_stability(AWVALID, AWREADY)) else $error("%s: AWVALID unstable", NAME);
    assert property (p_valid_stability(WVALID, WREADY)) else $error("%s: WVALID unstable", NAME);
    assert property (p_valid_stability(ARVALID, ARREADY)) else $error("%s: ARVALID unstable", NAME);
    assert property (p_valid_stability(BVALID, BREADY)) else $error("%s: BVALID unstable", NAME);
    assert property (p_valid_stability(RVALID, RREADY)) else $error("%s: RVALID unstable", NAME);

    // 2. No X/Z on VALID signals after reset deasserts
    property p_no_xz(sig);
        @(posedge clk) disable iff (!rst_n)
        !$isunknown(sig);
    endproperty
    assert property (p_no_xz(AWVALID)) else $error("%s: AWVALID is X/Z", NAME);
    assert property (p_no_xz(WVALID)) else $error("%s: WVALID is X/Z", NAME);
    assert property (p_no_xz(ARVALID)) else $error("%s: ARVALID is X/Z", NAME);
    assert property (p_no_xz(BVALID)) else $error("%s: BVALID is X/Z", NAME);
    assert property (p_no_xz(RVALID)) else $error("%s: RVALID is X/Z", NAME);

    // Tracking registers
    logic [7:0] w_count, r_count;
    logic [7:0] exp_wlen, exp_rlen;
    logic [ID_WIDTH-1:0] active_wid;
    logic pending_b;

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            w_count <= '0;
            r_count <= '0;
            exp_wlen <= '0;
            exp_rlen <= '0;
            active_wid <= '0;
            pending_b <= 1'b0;
        end else begin
            // Write length tracking
            if (AWVALID && AWREADY) begin
                exp_wlen <= AWLEN;
                active_wid <= AWID;
            end
            
            // WLAST beat counting
            if (WVALID && WREADY) begin
                if (WLAST) begin
                    w_count <= '0;
                    pending_b <= 1'b1;
                end else begin
                    w_count <= w_count + 1;
                end
            end
            
            // Read length tracking
            if (ARVALID && ARREADY) begin
                exp_rlen <= ARLEN;
            end
            
            // RLAST beat counting
            if (RVALID && RREADY) begin
                if (RLAST) begin
                    r_count <= '0;
                end else begin
                    r_count <= r_count + 1;
                end
            end
            
            // B channel tracking
            if (BVALID && BREADY) begin
                pending_b <= 1'b0;
            end
        end
    end

    // 3. WLAST beat count must equal AWLEN+1
    property p_wlast_count;
        @(posedge clk) disable iff (!rst_n)
        (WVALID && WREADY && WLAST) |-> (w_count == exp_wlen);
    endproperty
    assert property (p_wlast_count) else $error("%s: WLAST asserted at wrong beat count", NAME);

    // 4. RLAST beat count must equal ARLEN+1
    property p_rlast_count;
        @(posedge clk) disable iff (!rst_n)
        (RVALID && RREADY && RLAST) |-> (r_count == exp_rlen);
    endproperty
    assert property (p_rlast_count) else $error("%s: RLAST asserted at wrong beat count", NAME);

    // 5. BRESP only after WLAST accepted
    property p_bresp_after_wlast;
        @(posedge clk) disable iff (!rst_n)
        BVALID |-> pending_b;
    endproperty
    assert property (p_bresp_after_wlast) else $error("%s: BVALID without pending WLAST", NAME);

    // 6. BID must match AWID of the transaction
    property p_bid_match;
        @(posedge clk) disable iff (!rst_n)
        (BVALID && BREADY) |-> (BID == active_wid);
    endproperty
    assert property (p_bid_match) else $error("%s: BID does not match AWID", NAME);

endmodule
