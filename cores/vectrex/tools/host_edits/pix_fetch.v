    // Vectrex copy (tools/host_edits/pix_fetch.v, put here by gen_mono.py): HDMI lines and A/V lines are fetched side by side, word by word, instead of one whole line after the other.
    // Why: at 848 x 1080 1:1 an HDMI line has 14.8 us (1111 ui_clk) from its request to its first pixel. The fetcher of the PET copy never stopped an A/V request
    // (two lines, 212 reads), so an HDMI request behind one came too late whenever the smooth renderer was writing: that line was dropped (the HDMI streaks). An A/V row has
    // 77 us, so it can wait: every free command slot goes to the HDMI line first, the A/V lines take what is left and go on where they were.
    //   - each read in flight carries where its word goes (a tag in rt, reads come back in order), so nothing has to land before the other side starts;
    //   - v_first keeps the core's engine (the renderer) off the DDR2 while an HDMI line is being read: one burst of reads, no bus turn-arounds in it (mig_arb);
    //   - v_urgent (before the RISC-V too) after 400 clocks for an HDMI line as before, and after 2000 clocks for an A/V request (its deadline is about 5700).
    reg [31:0] n_addr;                  // the HDMI request, taken on its toggle
    reg        nxt = 1'b0;
    reg [7:0]  n_n;
    reg [1:0]  n_slot;
    reg        n_sm;
    reg [11:0] n_tag;
    // the HDMI line being read
    reg        h_act = 1'b0;            // reads still to issue
    reg        h_open = 1'b0;           // the line is not complete (issued or in flight)
    reg        h_gen = 1'b0;            // toggles per line: a stopped line's reads in flight do not complete the next one
    reg [26:0] h_a;
    reg [7:0]  h_left, h_wa;
    reg [1:0]  h_slot;
    reg        h_sm;
    reg [11:0] h_tag;
    reg [9:0]  h_age = 10'd0;
    // the A/V request (T265 P4): from av_rgb's clock (stable from its toggle to the next request)
    (* ASYNC_REG = "TRUE" *) reg [2:0] u_aq = 3'd0;
    reg          a_pend = 1'b0;         // an A/V request taken, its lines not all started
    reg          a_act = 1'b0;          // an A/V line has reads to issue
    reg          a_open = 1'b0;         // the request is not complete
    reg          a_gen = 1'b0;
    reg          a_ln = 1'b0;           // the next A/V line of the request is its second
    reg          c_ln = 1'b0, c_last = 1'b0;
    reg  [26:0]  a_a;
    reg  [7:0]   a_left, a_cnt;
    reg  [11:0]  a_age = 12'd0;
    reg  [26:4]  q_addr;
    reg  [15:0]  q_stride;
    reg  [7:0]   q_n;
    reg          q_two, q_pair;
    // the reads in flight, in order (at most mig_arb's V_READS = 8): {A/V, generation, last of its line / request, second A/V line, drop, place}
    (* ram_style = "distributed" *) reg [13:0] rt [0:15];
    reg  [3:0]   rt_w = 4'd0, rt_r = 4'd0;
    wire [13:0]  rq = rt[rt_r];
    wire         r_av = rq[13], r_gen = rq[12], r_last = rq[11], r_ln = rq[10], r_drop = rq[9];
    wire [8:0]   r_at = rq[8:0];

    reg        done_tgl = 1'b0;
    reg [1:0]  done_slot = 2'd0;
    reg [11:0] done_tag = 12'hFFF;
    assign fd_tgl = done_tgl; assign fd_slot = done_slot; assign fd_tag = done_tag;

    // the still word from vclk: one entry, full while its toggle differs from the ack
    reg          st_tgl = 1'b0, st_ack = 1'b0;
    reg  [127:0] st_d;
    reg  [26:4]  st_a;
    wire         st_pend = u_st[1] != st_ack;

    assign v_en       = st_pend || h_act || a_act;
    assign v_cmd      = st_pend ? 3'b000 : 3'b001;
    assign v_addr     = st_pend ? {1'b0, st_a, 3'b000} : h_act ? h_a : a_a;
    assign v_wdf_data = st_d;
    assign v_wdf_mask = 16'h0000;
    assign v_wdf_wren = st_pend;
    wire rd_go = v_rdy && !st_pend;
    wire h_go  = rd_go && h_act;
    wire a_go  = rd_go && !h_act;
    assign a_wd   = v_rd_data;
    assign a_we_a = v_rd_data_valid && r_av && !r_ln;
    assign a_we_b = v_rd_data_valid && r_av && r_ln;
    assign a_wa   = r_at;
    wire rq_edge = u_rq[2] != u_rq[1];
    wire aq_edge = u_aq[2] != u_aq[1];
    assign v_first = h_act || (a_act && v_urgent);

    always @(posedge ui_clk) begin
        u_rq  <= {u_rq[1:0], rq_tgl};
        u_aq  <= {u_aq[1:0], a_rq_tgl};
        u_st  <= {u_st[0], st_tgl};
        if (v_rdy && st_pend) st_ack <= ~st_ack;

        // reads out
        if (rd_go) begin
            rt[rt_w] <= h_act ? {1'b0, h_gen, h_left == 8'd1, 1'b0, h_sm && h_wa[7], h_sm ? {h_slot, h_wa[6:0]} : {h_slot[0], h_wa}}
                              : {1'b1, a_gen, a_left == 8'd1 && c_last, c_ln, 1'b0, q_pair, a_cnt};
            rt_w <= rt_w + 4'd1;
        end
        if (h_go) begin
            h_a <= h_a + 27'd8; h_wa <= h_wa + 8'd1; h_left <= h_left - 8'd1;
            if (h_left == 8'd1) h_act <= 1'b0;
        end
        if (a_go) begin
            a_a <= a_a + 27'd8; a_cnt <= a_cnt + 8'd1; a_left <= a_left - 8'd1;
            if (a_left == 8'd1) a_act <= 1'b0;
        end

        // words in
        if (v_rd_data_valid) begin
            rt_r <= rt_r + 4'd1;
            if (!r_av && !r_drop) lb[r_at] <= v_rd_data;       // (drop: four slots of 128 words, a word past the slot is not written into the next one)
            if (r_last) begin
                if (!r_av) begin
                    if (h_open && r_gen == h_gen) begin h_open <= 1'b0; done_tag <= h_tag; done_slot <= h_slot; done_tgl <= ~done_tgl; end
                end else if (a_open && r_gen == a_gen) begin a_open <= 1'b0; a_done_tgl <= ~a_done_tgl; end
            end
        end

        // an A/V request: its first line, then its second
        if (a_pend && !a_act) begin
            a_act  <= q_n != 8'd0;
            a_a    <= {1'b0, a_ln ? q_addr + {7'd0, q_stride[15:4]} : q_addr, 3'b000};
            a_left <= q_n; a_cnt <= 8'd0;
            c_ln   <= a_ln; c_last <= a_ln || !q_two;
            a_ln   <= 1'b1;
            if (a_ln || !q_two) begin
                a_pend <= 1'b0;
                if (q_n == 8'd0) begin a_open <= 1'b0; a_done_tgl <= ~a_done_tgl; end
            end
        end
        if (aq_edge) begin                                      // (a request still open here is late: it is stopped)
            a_pend <= 1'b1; a_ln <= 1'b0; a_act <= 1'b0; a_open <= 1'b1; a_gen <= ~a_gen;
            q_addr <= a_rq_addr; q_stride <= a_rq_stride; q_n <= a_rq_n; q_two <= a_rq_two; q_pair <= a_rq_pair;
        end

        // an HDMI request starts at once; a line still being read is stopped (it is late anyway)
        nxt <= rq_edge;
        if (rq_edge) begin
            h_act <= 1'b0; h_open <= 1'b0;
            n_addr <= la; n_n <= rq_n; n_slot <= rq_slot; n_sm <= rq_sm; n_tag <= rq_tag;
        end
        if (nxt) begin
            h_act  <= n_n != 8'd0; h_open <= n_n != 8'd0; h_gen <= ~h_gen;
            h_a    <= {1'b0, n_addr[26:4], 3'b000};
            h_left <= n_n; h_wa <= 8'd0;
            h_slot <= n_slot; h_sm <= n_sm; h_tag <= n_tag;
        end

        if (!h_open) h_age <= 10'd0;
        else if (h_age != 10'h3FF) h_age <= h_age + 10'd1;
        if (!a_open) a_age <= 12'd0;
        else if (a_age != 12'hFFF) a_age <= a_age + 12'd1;
        v_urgent <= (h_act && h_age >= 10'd400) || (a_act && a_age >= 12'd2000);
        if (ui_rst) begin
            nxt <= 1'b0; h_act <= 1'b0; h_open <= 1'b0; a_pend <= 1'b0; a_act <= 1'b0; a_open <= 1'b0; rt_w <= 4'd0; rt_r <= 4'd0;
        end
    end

