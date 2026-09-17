

FileEncoding, UTF-8



; 是否内测版本

betaBuild:=0



name_en:="Lyrio"
name_zh:="Lyrio"
version:="1.0.0"
versionFilename:="version.txt"
ahkFilename:="Lyrio.ahk"
binaryFilename:="Lyrio.exe"
downloadFilename:="Lyrio.zip"
downloadUrl:=""



if(betaBuild=1) {

	version:=version . " BETA"

}

