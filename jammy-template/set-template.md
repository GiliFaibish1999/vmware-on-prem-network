# Template settings
## OVA File
1) download ova from "https://cloud-images.ubuntu.com/jammy/20260320/jammy-server-cloudimg-amd64.ova"
2) log to your esxi host client
3) in your esxi host client go to Virtual Machines
4) click Create / Register VM 
5) Choose "Deploy a virtual machine from an OVF or OVA file"
6) paste your OVA file, and set the requiered things
7) Click "FINISH" and wait for the VM 
8) run the script jammy.sh
9) In esxi host client, go to : 
```
jammy-vm → Edit → VM Options → Advanced → Configuration Parameters
```
and add : 
```
guestinfo.metadata.encoding = base64
guestinfo.metadata          = <content of metadata.b64>
guestinfo.userdata.encoding = base64
guestinfo.userdata          = <content of userdata.b64>
```

10) go in the vm, and run the script in-vm.sh there
11) check :
```
jammy-vm → Edit → VM Options → Advanced → Configuration Parameters
```
temporary GuestInfo parameters should diappear, if not - remove them.
```
guestinfo.metadata.encoding
guestinfo.metadata
guestinfo.userdata.encoding
guestinfo.userdata
```
12) go to Vsphere, and create a template from this vm.