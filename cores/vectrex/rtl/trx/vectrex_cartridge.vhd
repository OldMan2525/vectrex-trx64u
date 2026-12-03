-- Vectrex cartridge for TRX64U-MultiCore: replaces Vectrex_MiSTer's rtl/vectrex_cartridge.vhd (same entity name and ports, plus dl_q).
-- Written for this project. Standard cartridges only: up to 64 KB in block RAM (the Artix-7 50T partition cannot hold the 192 KB flash
-- image of the upstream file), with PB6 bank switching for 64 KB images (as upstream: PB6 is address bit 15 when the VIA drives it, else the
-- top address bit of the loaded image). No SST39SF020A flash, no EEPROMs, no save data: those ports are idle.
-- Loading: while download = '1' every download_wr writes download_data at download_addr (bytes 0..65535); the address mask is learned from
-- the highest address written, as upstream. dl_q reads the byte at download_addr back (one clock later) so the app can verify the image.
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity vectrex_cartridge is
generic (EEPROM_WRITE_CLOCKS : natural := 120000);
port
(
	clock         : in  std_logic;
	reset         : in  std_logic := '0';
	eeprom_kind   : in  std_logic_vector(2 downto 0) := "000";

	download      : in  std_logic;
	download_wr   : in  std_logic;
	download_addr : in  std_logic_vector(24 downto 0);
	download_data : in  std_logic_vector(7 downto 0);

	backup_addr   : in  std_logic_vector(17 downto 0) := (others => '0');
	backup_data   : in  std_logic_vector(7 downto 0) := (others => '0');
	backup_wr     : in  std_logic := '0';
	backup_req    : in  std_logic := '0';
	backup_ready  : out std_logic := '0';
	backup_q      : out std_logic_vector(7 downto 0);
	flash_enabled : out std_logic;
	cart_busy     : out std_logic;
	cart_changed  : out std_logic := '0';
	cart_sector   : out std_logic_vector(5 downto 0) := (others => '0');

	cpu_strobe   : in  std_logic;
	cpu_addr     : in  std_logic_vector(15 downto 0);
	cpu_data_out : in  std_logic_vector(7 downto 0);
	cpu_rw       : in  std_logic;
	cpu_selected : out std_logic;
	cpu_data_in  : out std_logic_vector(7 downto 0);

	pb6_out : in  std_logic;
	pb6_oe  : in  std_logic;
	pb6_in  : out std_logic;
	irq_n   : in  std_logic;

	dl_q    : out std_logic_vector(7 downto 0)
);
end vectrex_cartridge;

architecture rtl of vectrex_cartridge is
	type cart_memory_t is array(0 to 65535) of std_logic_vector(7 downto 0);
	signal cart_memory    : cart_memory_t;
	attribute ram_style : string;
	attribute ram_style of cart_memory : signal is "block";
	signal download_q     : std_logic := '0';
	signal cart_present_q : std_logic := '0';
	signal addr_mask      : std_logic_vector(15 downto 0) := (others => '0');
	signal pb6_level      : std_logic;
	signal standard_addr  : std_logic_vector(15 downto 0);
	signal cart_select    : std_logic;
	signal cpu_data_q     : std_logic_vector(7 downto 0) := (others => '0');
	signal dl_store       : std_logic;
begin
	flash_enabled <= '0';
	cart_busy     <= '0';
	backup_ready  <= '0';
	backup_q      <= (others => '0');
	cart_changed  <= '0';
	cart_sector   <= (others => '0');

	dl_store <= '1' when download_addr(24 downto 16) = "000000000" else '0';

	-- port A: the load port (write, read back); port B: the CPU (one process per port, the dual-port block RAM template)
	process(clock)
	begin
		if rising_edge(clock) then
			if download = '1' and download_wr = '1' and dl_store = '1' then
				cart_memory(to_integer(unsigned(download_addr(15 downto 0)))) <= download_data;
			end if;
			dl_q <= cart_memory(to_integer(unsigned(download_addr(15 downto 0))));
		end if;
	end process;
	process(clock)
	begin
		if rising_edge(clock) then
			cpu_data_q <= cart_memory(to_integer(unsigned(standard_addr)));
		end if;
	end process;

	process(clock)
	begin
		if rising_edge(clock) then
			download_q <= download;
			if download_q = '0' and download = '1' then
				cart_present_q <= '0';
				addr_mask      <= (others => '0');
			elsif download = '1' and download_wr = '1' and dl_store = '1' then
				cart_present_q <= '1';
				if (download_addr(15 downto 0) and not addr_mask) /= X"0000" then
					addr_mask <= addr_mask(14 downto 0) & '1';
				end if;
			end if;
		end if;
	end process;

	-- PB6 released: the pin reads high for a 64 KB (banked) image, low for smaller ones (upstream's rule without an EEPROM)
	pb6_level <= pb6_out when pb6_oe = '1' else addr_mask(15);
	pb6_in    <= pb6_level;

	cart_select   <= '1' when cart_present_q = '1' and cpu_addr(15) = '0' else '0';
	cpu_selected  <= cart_select;
	standard_addr <= (pb6_level & cpu_addr(14 downto 0)) and addr_mask;
	cpu_data_in   <= cpu_data_q;
end rtl;
