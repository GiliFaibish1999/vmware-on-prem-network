###########
# Macbook #
###########
# 1. insert USB
diskutil list

# search for "(external, physical)"
# something like /dev/disk18 (external, physical)
diskutil eraseDisk MS-DOS ESXIUSB MBRFormat /dev/disk18

###########
# Windows #
###########
# 1. Download Rufus
# 2. Insert USB
# 3. Select ESXi ISO
# Choose:
# Write in ISO mode (recommended)
