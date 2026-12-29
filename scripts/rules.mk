ifeq ($(BUILDDIR),)
	BUILDDIR=build
endif
SILENTCMD=
ifndef VERBOSE
	SILENTCMD=@
endif

ZIP:=$(shell which zip 2>/dev/null)
ifeq (, $(ZIP))
$(warning "No zip in $(PATH), make ip will not generate zip file")
endif

OUTFILE?=out
PWD=$(CURDIR)
SRCDIR?=$(PWD)/src
BSV=bsc

BSV_TOOLS_PY:=$(BSV_TOOLS)/scripts/bsvTools.py
BSV_DEPS:=$(BSV_TOOLS)/scripts/bsvDeps.py

BASH:=$(shell which bash)
RM:=$(shell which rm)
MKDIR:=$(shell which mkdir)

BSV_INCLUDEDIR?=$(PWD)/include

USED_DIRECTORIES := $(BUILDDIR) $(BSV_INCLUDEDIR) $(EXTRA_DIRS)

EMPTY :=
SPACE := $(EMPTY) $(EMPTY)
join-with = $(subst $(SPACE),$1,$(strip $2))

LIBRARIES_BASE = %/Libraries $(SRCDIR) $(TEST_DIR) $(EXTRA_BSV_LIBS) $(BSV_INCLUDEDIR)
LIBRARIES=$(call join-with,:,$(LIBRARIES_BASE))

CXXFLAGS:=$(CXXFLAGS_EXTRA)
ifdef CXX_COMPAT
CXXFLAGS += -D_GLIBCXX_USE_CXX11_ABI=0 
endif

ifdef CXX_NO_OPT
CXXFLAGS += -O0
else
CXXFLAGS += -O3
endif

ifndef PARALLEL_SIM_LINK
PARALLEL_SIM_LINK:=8
endif

BSC_FLAGS=-parallel-sim-link $(PARALLEL_SIM_LINK) \
          $(EXTRA_FLAGS)

ifdef VERBOSE
BSC_FLAGS += -v
endif

ifeq ($(SIM_TYPE), VERILOG)
VERILOGDIR?=$(BUILDDIR)/verilog
override VERILOGDIR:=$(abspath $(VERILOGDIR))
EXTRA_VERILOG_LIBS?=
VSIM?=modelsim
BASEPARAMS=-verilog -vdir $(VERILOGDIR) -vsearch +:$(EXTRA_VERILOG_LIBS) -vsim $(VSIM)
BASEPARAMS_SIM=-verilog -vdir $(VERILOGDIR) -vsearch +:$(EXTRA_VERILOG_LIBS) -vsim $(VSIM)
COMPILE_FLAGS=-fdir $(PWD) -simdir $(BUILDDIR) -bdir $(BUILDDIR) -info-dir $(BUILDDIR) -p $(LIBRARIES)
COMPLETE_FLAGS=$(BASEPARAMS) $(COMPILE_FLAGS)
USED_DIRECTORIES += $(VERILOGDIR)
BSC_FLAGS += -D VERILOG

ifdef VIVADO_ADD_PARAMS
VIVADO_ADD_PARAMS := --additional $(VIVADO_ADD_PARAMS)
endif

ifdef VIVADO_INCLUDES
VIVADO_INCLUDES := --includes $(VIVADO_INCLUDES)
endif

ifdef CONSTRAINT_FILES
CONSTRAINT_FILES := --constraints $(CONSTRAINT_FILES)
endif

ifdef IGNORE_MODULES
	EXCLUDED_VIVADO := --exclude  $(addsuffix .v, $(IGNORE_MODULES))
endif

ip_clean:
	$(RM) -rf $(BUILDDIR)/ip/$(PROJECT_NAME)
	$(RM) -f $(BUILDDIR)/ip/$(PROJECT_NAME).zip

ip: compile_top ip_clean
	@echo "Creating IP $(PROJECT_NAME)"
	$(SILENTCMD)cd $(BUILDDIR); $(BSV_TOOLS_PY) . mkVivado $(PROJECT_NAME) $(TOP_MODULE) --verilog_dir $(VERILOGDIR) $(VERILOGDIR_EXTRAS) $(EXCLUDED_VIVADO) $(VIVADO_ADD_PARAMS) $(VIVADO_INCLUDES) $(CONSTRAINT_FILES)
ifneq (, $(ZIP))
	$(SILENTCMD)cd $(BUILDDIR)/ip && $(ZIP) -r $(PROJECT_NAME).zip $(PROJECT_NAME)
endif

compile_top: $(BUILDDIR)/bsc_defines | directories
	$(SILENTCMD)$(BSV) -elab -verilog $(COMPLETE_FLAGS) $(BSC_FLAGS) -g $(TOP_MODULE) -u $(SRCDIR)/$(MAIN_MODULE).bsv

ifdef PART
PART:= --part $(PART)
endif

ifdef SCRIPT
SCRIPT:= --script $(SCRIPT)
endif

vivado_tcl_clean:
	$(RM) -rf $(BUILDDIR)/$(PROJECT_NAME)

vivado_tcl: compile_top vivado_tcl_clean clean
	$(SILENTCMD)cd $(BUILDDIR); $(BSV_TOOLS_PY) $(PWD) \
	mkVivadoTCL $(PROJECT_NAME) \
				$(TOP_MODULE) \
				--verilog_dir $(VERILOGDIR) $(VERILOGDIR_EXTRAS) \
				$(EXCLUDED_VIVADO) \
				$(VIVADO_INCLUDES) \
				$(PART) \
				$(SCRIPT)

else
BASEPARAMS=-sim
BASEPARAMS_SIM=$(BASEPARAMS)
COMPILE_FLAGS=-fdir $(PWD) -simdir $(BUILDDIR) -bdir $(BUILDDIR) -info-dir $(BUILDDIR) -p $(LIBRARIES)
COMPLETE_FLAGS=$(BASEPARAMS) $(COMPILE_FLAGS)
endif

SRCS=$(wildcard $(SRCDIR)/*.bsv)
ifdef TEST_DIR
SRCS+=$(wildcard $(TEST_DIR)/*.bsv)
endif
$(shell $(BSV_DEPS) $(SRCDIR) $(TEST_DIR) $(BUILDDIR) $(RUN_TEST) > .deps)
include .deps

$(USED_DIRECTORIES):
	$(MKDIR) -p $@

.DEFAULT_GOAL := all
all: sim

.PHONY: force
$(BUILDDIR)/bsc_defines: force
	@echo '$(shell echo $(BSC_FLAGS) | sed -r "s/'/'\\\''/g")' | cmp -s - $@ || (echo '$(shell echo $(BSC_FLAGS) | sed -r "s/'/'\\\''/g")' > $@ ; $(MAKE) clean_project)

directories: $(USED_DIRECTORIES)

compile: $(BUILDDIR)/bsc_defines | directories
	$(SILENTCMD)$(BSV) -elab $(COMPLETE_FLAGS) $(BSC_FLAGS) -g $(TESTBENCH_MODULE) -u $(TESTBENCH_FILE)

$(BUILDDIR)/$(OUTFILE): compile
	@echo Linking $@...
	$(SILENTCMD)cd $(BUILDDIR); CXXFLAGS="$(CXXFLAGS)" $(BSV) -e $(TESTBENCH_MODULE) -o $(notdir $@) $(BSC_FLAGS) $(BASEPARAMS_SIM) $(addprefix -l , $(EXTRA_LIBRARIES)) $(C_FILES) $(CPP_FILES)
	@echo Linking finished

sim: $(BUILDDIR)/$(OUTFILE)
	@echo Simulating $<
	$(SILENTCMD)cd $(BUILDDIR) && $(BASH) -c './$(OUTFILE) $(RUN_FLAGS) | tee simresult.tmp; (! grep -q "ERROR" simresult.tmp); retVal=$$?; $(RM) simresult.tmp; exit $${retVal}'

# BSC compiles foreign C/C++ sources into objects alongside the sources.
# Relative source paths are resolved from BUILDDIR, where linking runs.
BDPI_OBJECTS = $(addsuffix .o,$(basename $(filter %.c %.cc %.cpp %.cxx,$(C_FILES) $(CPP_FILES))))
BDPI_CLEAN_FILES = $(filter /%,$(BDPI_OBJECTS)) $(addprefix $(BUILDDIR)/,$(filter-out /%,$(BDPI_OBJECTS)))

clean:
	@echo "Cleaning working files"
	$(SILENTCMD)$(RM) -f -- $(BDPI_CLEAN_FILES)
	$(SILENTCMD)$(RM) -f $(BUILDDIR)/*.bo
	$(SILENTCMD)$(RM) -f $(BUILDDIR)/*.ba
	$(SILENTCMD)$(RM) -f $(BUILDDIR)/*.o
	$(SILENTCMD)$(RM) -f $(BUILDDIR)/$(OUTFILE)

# clean build files except libraries
BINS=$(addprefix $(BUILDDIR)/,$(notdir $(basename $(SRCS))))
# also add libraries which specifically request a rebuild
BINS+=$(addprefix $(BUILDDIR)/,$(notdir $(basename $(REBUILD_LIBRARIES))))
clean_project:
	$(SILENTCMD)$(RM) -f $(addsuffix .bo,$(BINS))
	$(SILENTCMD)$(RM) -f $(addsuffix .ba,$(BINS))
	$(SILENTCMD)$(RM) -f $(addsuffix .o,$(BINS))
	$(SILENTCMD)$(RM) -f $(BUILDDIR)/$(OUTFILE)

clean_all: clean
	@echo "Cleaning all files"
	$(SILENTCMD)$(RM) -rf $(BUILDDIR)
