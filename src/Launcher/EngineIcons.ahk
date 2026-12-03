; ==================================================================
; 启动器 —— 搜索引擎磁贴的官方图标（内嵌 PNG，随脚本一起编译）
;   为什么内嵌而不是下载：exe 是**单文件**分发（CI 只产一个 exe），运行目录里没有
;   Data\launcher_icons 可供读写；早期「后台抓官网 favicon」那套在正式版里连脚本文件
;   都不存在，磁贴会一直停在「品牌色块 + 首字母」。内嵌后无网络、无外部文件依赖，
;   任何 DPI 都按目标像素重采样，不会糊。
;   素材（官方原始 SVG，仅用于标识对应的搜索引擎，商标归各自所有者）：
;     · Google「G」    commons.wikimedia.org → Google "G" logo.svg
;     · Bing Fluent    commons.wikimedia.org → Bing Fluent Logo.svg
;   构建期用 sharp 渲染成 128×128 透明底 PNG（palette 128 色，单张 ≈4 KB）再 base64 内嵌。
;   绘制侧只认 id：LauncherDrawEngineLogo（Paint.ahk）→ LauncherEngineIconBitmap。
; ==================================================================

; 进程内位图缓存（键 `id|px`；0 = 解码失败，留负缓存避免每帧重试）
LauncherEngineIconBitmaps := Map()

; 认识的引擎 id。引擎表（WebSearch.ahk 的 LauncherWebEngines）加新家时，这里要同步加分支。
LauncherEngineIconKnown(id) {
    return (id = "google" || id = "bing")
}

; 128×128 PNG 的 base64 原文（static：只构造一次，避免每次绘制拼接长字符串）
LauncherEngineIconPng(id) {
    static google := (
        "iVBORw0KGgoAAAANSUhEUgAAAIAAAACACAMAAAD04JH5AAADAFBMVEVMaXFRWfv/kE0zqFJPrldBhPPpQjTRAAZ8/2ZV"
        . "qv9Ch/b/Skczp1JjYUo0qFNChfRTb/8/g/RBhfP7vAXpQzX6vAXrQzVDh/jpQjVChPP4tQDrQjQ4n0I1rFTnPzLtQzX6"
        . "vAXsQzXpQjS+QTLuOTgwo076uwUxn040qVPqQTMyp1E0q1TsQzUzqVMzqlTdPC/qQjMyp0/mQTPtRDUzqFLoPzM0qlQz"
        . "qFIypVA0qFIzqFLrQzQzqVPmPjL8vgTmQjLqQjQ0qVM/gvMxpVHwuQDrQjTsQjT2ugIyplDrQzTqQjT8vQTqQjMzqFIy"
        . "p1IzqFI0qFI+fu88gug1qVJAhPNBhPT6uwPqQjRCh/bqQjM2qlL5vADgQDJBhvVBhPQzqFIzp1L7vQRDh/jtQzUzqFIt"
        . "pVL8vQPqQTU+g/NBhPNChfQypVBAhfTwRDbqQzPrQjRCh/j8vQP7vgRChvbpQTRChvbeUyrrQjQyp1Myp1DrQjRBhfVA"
        . "hvT4ugT5uwL6vAJAg/T7vQT7vQTrQjTnQDT9vAL4vARBhPI9krr7vANChvdDiPf0uQf8vQQ0qlT7vQT7xAVDh/j8vwT5"
        . "ugPrQDNAg/ZBg/RChfYyp077vgLoQTQzqFP4ugNAhfM/g/PoQzU/j9D7vgTyYyk6lKGQsy/xbiKotyc3mI7oYCb5vQM7"
        . "laI0qFPqQzVChfT7vAVFjP9ChfTqQzX3RzhChvY3slg2r1Y1rVVHjv/5Rzj2Rjc2sVftRDXzRjf/wgXqRDQ0qFU1qlTx"
        . "RTb/xwVGjf83qFLqPTf8vgT7uwY3s1j5vAX/vQHvRDZDiPlFiv4pp1j/vwX8wwJEiftDg/7/yQT/xQUzqkr7SDkzqU79"
        . "vwRHj/9DhPovqFX6vAbwaCY7mKJBiOj5SDhGrU42pmL6sgn3khb7qA5YrUbauRL3nRL0hRs/j8k4oHzkuw5mrkDyeSDH"
        . "txmNsjFAjdY0p1g2o205nYntWC21tiHwuwl6sDhKlv/sTzHrSTTtUDGgsynrSTOitCjWVY09AAAAq3RSTlMAAwL+Avz9"
        . "AQEDdwL8Av77AUT+/P7+/Zz9/gOIBP0s5/33/gMEGP0Q1Wx59eDN8AxkJzLwmybpxlViodH6HacXm+EnLgyjsSA7xI7a"
        . "ebVnktoYCQpsfmq+/UD9ERK1j65w4O7WgTb2WjphdESI+4C4lcaRy4XXB5RcTqr3SjVeUne3ostRcjv9/tHeoS59ie7+"
        . "5udDSTBGq0eDdL1IVFc55ZrQiLeGox0hPzuu9ATrAAAACXBIWXMAALiMAAC4jAHM9rsvAAALdklEQVR42sVbeVRTVx6+"
        . "QMiDIXmkTGSChmBM2PddQAVE3Hfc6zru1q2txbWtrVaqdqydqtVus8+Zc3JOJM+8aEJUAopAxK2u1Wmx085MZ99nOvvv"
        . "voAmJm/LS/T3B+gx3O973/f73fvdxxEhUUXEGeOYPzQOLzpUMHHQ5vpt2+prNm96t+BQ0fBG5l/ijAYUrjIYCPiar1s5"
        . "aHRVisZlP3XzJgWFv9ld+pSq0YNW6vIxTUM4OCiNgG4sLahfqnfepFzuFrVGrtHIccE3taXF7aJu2vVL6wt0AE8YlSF+"
        . "+EiEInUTZ+vtlLMFADVqy6PFEGpxUZR+9kTMIdIQWvjqzNl6yt4Cz2vhKtCkxQ4cCqpDRwHDF21OsVOAbhFS8DE7lTJe"
        . "BxQipcPDYxBzt+kpt0D0fg7uU/r6Ig97KRUHKn5n9DoqUa62iKtEeQulry+FkSCkqV9av46yyC3BlDyRKh5fLUEEpQHl"
        . "Tyw+lRgcvIdCb85KAgUpAnTQ3KreluDhGQou5+ifIEOMeHjCiPLHr3OK9t5vLjVUykqkFG0DYUBFu6So7yWC21mTjwyi"
        . "5S8olv74/Xtk765SZBTTCAbUON7eIreEqjT2lENiNDCg6g2nEtWW0JXcta4AEcLxS6sojSWkpUl0bhLKwIh0OZQ8tPjQ"
        . "B9R4gQSMqCjFGXL8RGqQQHwDxteEHN8+CEUSwvB1OeF5fmH4kWj4UvsTxCfQ/HHh6D/B+ASxrVc4vlrNpFKNRq0ODT40"
        . "wHqhzw/QlhaXy2m3250uV4sFaEjWH/B3uwXtfxA8IZq7i3Oqxs3eMHvX0pxiN3XTGTAyisGH9JPi4h9ADWQtSr+rJnNu"
        . "6XzmgIkzzi+dm1lTpacgtmqCx0eEcjS/AXK5k9JvyNQZ/TcwXeYGPeXyoSAK34AyeQ+AIRqnPWd9qeeeFqkk+ivS4LmN"
        . "6TblQHxWB7H/gJBIV+zmaQCNm6oqyMdpJY4IcHHF0W/+uzm9/TFG1POjGMRnwJBEKiUzn/Pqia+v1YP0dkYEcfgGtJLn"
        . "BJC7XDXVkJTjeO4xBCoaR8EwiZl/vAXmL+UmANlyt6BLL1ylGjetc2tEPT8IMJHTAJBzw3BkjBR6ndld7LSLwSfQ8BT3"
        . "EM7jdHOj8FAHkb4oZ7wIfFj6R72aMxz4romibroQ6qsbhWdAmIAx3/78zPkzrPjuTLHXqzgiTsQPDETfajv4xV/PnwlI"
        . "QW1xZYpL9Z6TFYkQ4Oklp9Ou/Oyn5y1nAob69UjSHVuAALOup5kvdNz+0jLkTID5qxHTTkEUgQY+CwTMF8xXfvlPPxvk"
        . "9nH5KC6c+HAM7+kwDzBDXcA2+DJQu1N0yBBWfHDgubY0M1MXbpt/59sIGnsBMoYXH1pwwunB5j4G5iuf/8trHuXUaKQi"
        . "wi3A+6f7BPDY4DWP6pZiHYpEj82BPgYXHsyjHA6UMDcAODBq7wMHPAw6rnxpYWyADhyOwmwACPzi1zsGmH0YwDz+G9sg"
        . "p9aHXQBw4LU2HwEezuNjEQAUGOHTAv02wDxqemvC3oG4BSac9lPAM4//PT+Xn4AqNvhSMQK8seK2vwKYwsEvvt8YfgcG"
        . "opdPB8Q3m9M+Ogb/zPP8aMfMNV8LrtbMXIUiAOFYW2ACA8wD9vA6oEL7v2o/Hly1f7URxQLCqywEBp+eMArxveONQN84"
        . "vj06uNres4BZgzmKAznQNoIXHxM4Gd8cXCVdfWE6LDFqSaAhwAq0vcbbAtIIXHxrGiwx5s3LLE14+e3wEkg4sf0wLPHi"
        . "io6ABNIur3iDfxeQQqA54eIRWOLt2+YBLD34dHh7oLmp5wNYgm0bSLv+bCT/NiRNgeOrYYmXWAgMvv6KgH1MEoHo9hmw"
        . "xCy2IbguYAqlEYg/uYaLQNurAo5CaQTu7HzSBGY+YQsYAlxNSDwOAhxjSIR5DD098P5lc/CHYSimADIxy1b85pgwb8XR"
        . "J2dwHEYDzB17wk2A2QlHLbnM1oWzwnsaNif1fIhD4V62Lmz7XpgVSLq6A8fyEayRbG+jkEgWfB5ojl+FU/Gxj1gUuC0g"
        . "EEhKRCe+ORITeIklEwrKZNIi2b7pAe+mfdXVffCHQiy4E3+Cu1gt6Hle5nlFF2gM7nV1/+LneYVIxncvGLnjKc46smph"
        . "TwLLPrQffh5221eu+x9HXebuv92/ZM3iI8BfsWjhnXgWAjNBQfyW1L8Lu7q7/nD37jk6o4HXBFUET01/nkWBpKsfAD0g"
        . "ALHUD/83v7107pyJpCukSqBCh7efSGBJ5SOxAkwT+Hhw71737+9fOmcymRR0boPE+3Es2tkezX4xUvW9ofAm0NXR8Z+o"
        . "uxjfJF0CFYpgcyC6/R0sgN9O0NX9939cMnnwTaQtIx3FSCAQgY4ENsCTiSP6f1nwYBCZ6bvUB49NsB6QJEEEeofFgYQT"
        . "8YcZBzzHweCH03fOC99EmrLHSmCgQqvmNAdWIKG/BbxfkvRNn8mroA8lmBBDLDgezebAxj78h++pmOkz+eADg84pQUsQ"
        . "i1b3JHGcxRFev7FJ85o+3yLpyUgbpAEj37raxIa/b1q/AjCIOJd1dP/PdNcf30S2Zh8NioEqJoLVAG8HGAbPtXlP3yMm"
        . "2MqWB8MgFq1tj2Y9jC8+9cABz8tCn+l7hAFdK56BKgLN6ElIYD+Kp3spAF324/us+JhB2VikjRGJv/rinCT2QLwGH0Re"
        . "BJYPO0ea2BnY8oYimYhhiI1FMzjwmfdTKuTDoNKqMHEwaE3OUsXIBIoQI0MRa3vmNHG8mljo1QEeAoV5rRwSmMh5jkWp"
        . "AkWAT01b0B6fxB1HIx75IbSMUwITqbDWDo0RQAE+odzy3Z6mBK53Mxt9DWC2w/RcmpOBSZFML6pD3BQImYxAdZPoz16/"
        . "1pwgRgAswVYbyUnAFEVas6cUQodrZURgdDwphSXZDvLWrU+aP05gvZSu9ROAYVDSyS0B7kVrXslYkEAlk3l3JEEAKayM"
        . "dmxltrUVL3Pj159eYzsH900LRCAGpWbQfAxIoJBcvrhQ1md3X3mW0y7Pyk0GeEbIszc++1VgG5LgUhwbsHvQM8mtPC5g"
        . "CqTDMaz8wNDCBi8ftKljJ5dkzLPS5INHOHvL9MnHAeJQdPsCtvNdhrKsfBIwRihaHZ227Nr3Kqcsy8rKWjalZFJG2TxH"
        . "J21SePM/a7rxl0/9GqHpYqAO7HMyRrlIEAOQQUG22hydnVarw2qFb3SrKUrhp97ZG3/+47VHzoOk4zMCG+A5wFNzHYIY"
        . "YBKkYtgwBS74Sga27uytP71+zceGpvb9XAFLhurKbEIZCKmzUb7z2NTzwjTOgAWNmM3fiKLKex6hAVaxNUB/O6OhyaFl"
        . "4DWPSc0XP2RvgAcMKpJbFSFlcCvKM48JScd38uJjFyro5NAywPMI0xDfvpZH/34GW7JD2ol98xgPIUClEnSeo615dIgZ"
        . "wDyeFIqPGYyttYaWAQSaHyCZSmik06LC8k5FCIdBYUtejGJVwkOlDDWUOELWiqTCAaFWDD6TeybnOUIjQpSiM7dOZKzH"
        . "kQPVlVtDIAIJUa4kPYgLLmTrhqxsKymRgoKEMIuUQV2wwYa6SQ5aig+kgk6uTBV1p3lEBO3QDKstWAqkwubIPQphNfg3"
        . "bUA9fXFtpy0qCCMUUTbr1MkNQT9+f9RWotSsWhz2SHEPD9Fx6uJ0yPBSX/bi/J0+GcfdKKEcSHj4zuTyCni7JItB0gtr"
        . "qD1aWeZgOJC8cRGkp8sqn9Eiiep7lRI/SGrFojzaSsO+wsKCxOCttNVWtqgiFbdwKP/3tWe11C0lGcMcVocNZ3PMg4wi"
        . "cTF/MQG2lc4un7I1tZ9zaMuzZENdxZT3aofZrJ0OB03bcNE07bB20q15GYuWDS3UMh9VorCUUsssrEwv3Dp5WeWk8tyM"
        . "qVMzMnLLJ1UeWLxleWqDp2W0ItD/DyJZq27o95gUAAAAAElFTkSuQmCC"
    )
    static bing := (
        "iVBORw0KGgoAAAANSUhEUgAAAIAAAACACAMAAAD04JH5AAADAFBMVEVMaXEHp90FrNoAut8JnNUac70gZbIAstcIWq8A"
        . "qsYJp9gLo+IOkM4fZ7UTgsYAyc0Ds+YUg8cKm9UFqNcPmNMOjswDmM0Ye8ICo80bcroDsOUCqc4Gm9MHndIBwNIedsEB"
        . "uMwFoNQDt+wjYLADr+AEndMBtdEBu9ECt+oCt+wCss0SiMsEnNMMl9IBtNAdbroDt+wgZ7YBrM8CvOcEr+MDtOoAydIG"
        . "reQNmdYbdb4WhMsXfMIcd8AQjcoBqNAYfMQccbshY7IBuewBvO8gaLQHmtIHlc8XgMYdb7wCtNEPjs4CrtQFr+UCuO0D"
        . "teIQkNEmV6sFqdoEk84EldEBuNIiZLYMldMCuO0Ayc8KodsbdsEVgsUTjM8Bt+sAxM8Buc0adroGrOMBv88fbLoAv88K"
        . "o94PlNMKn9ojX7AWg8cZesENmNUTicsOl9QMndgGq+IIp98Jo9wHqeAccbsRjs4XgMUQktEiYrEebLgVhcgFr+UlXK0h"
        . "ZbQCrc0gZ7QgaLUGreIKodsIpt4lWqwebrkdb7oDsuYkXa4Nm9cCq80Cps0ad78SjM0YfsQRkM8LndkNmdYcc7wUh8oC"
        . "sc0garYBs80VhMgFruQCtOgBuOoTiswiZLIDos0aecAZfMIJpN4YfcMjYbETi8wDoM0Sjc4bdr4fa7cCtukaeMAbdb4B"
        . "tc0farcQkNABus0JpNwbdb0Uh8kcc70YfsMDns4AwM0WgcUDnM4Bt80CqM0Cp80BvM0db7oCr80DpM4Aw80BuusCrs0B"
        . "vswCqc0Pk9IDms4Do80VhsoCv/UnV6oEseYBuM0QkdEiY7MhZrQAxs0DmM4XgccEls4bdL0oU6gebLcBu+4Ze8QXh88j"
        . "ZrgOltQFte4ElM4fcb8WgMQibL4CtdsAzdADp9gbfsoMoOADotkDntUedsMCrNgUkNYFsekga7oCt9QCvdscesYBv9cB"
        . "xNoCstYA1NkEl9QEndsSmNsKqMQBx/wViroQm90JrsUAydQNpOQYfrcQl8MafLUZiMW2Kv1wAAAA+nRSTlMARRciTVJW"
        . "AgMBEAVERU/+/UREOAlO/UP8REf7Za1BIf2Lc/4w58du+9X8j1YrfpTtxthG/Vetmvz9+f01prrNcPyk9PzVyOPp6Xb5"
        . "t95l5/3g/P6O5fKG6/f2/fm81PSw6fr58vD/////////////////////////////////////////////////////////"
        . "////////////////////////////////////////////////////////////////////////////////////////////"
        . "///////////////////////////////////////////////+R9V25gAAAAlwSFlzAAC4jAAAuIwBzPa7LwAADKxJREFU"
        . "eNrlm2dYFFcbhidsdFuQjSAhAoJiwYYl1tgVe9fYYupXQFBkRUUEAQEphiKrKCAalUiLolgjudSNouzaFSRYUOxiQU0s"
        . "STT5vrznnNndWeAgsy7jjzx/LJfy3vO85cycOcMwNUnMiAYPUbedJmLEEuYtSMqIxr5QqzUvhkyzYeRS4QHEzOAXrqmp"
        . "qa4lL9q2ZMRi4eOLhqRiZblqhrQQM2Kp0AAflWSxSlFrPhcJbQIAqLP0BK6azuMYYSsBAFJTDFKoNWOENUHMNM3iAKRE"
        . "KTSduzNS8VsDABNSNYMtGLlYOICUKGMpFJqx3QWbSjUAREV1u1TSU8bIBQM4Vk3dFBqYSnKBAO4FVldyt0udmwpCAADH"
        . "kmtSt3uu3RkB6kBCA0heesz1HQEIJMw7gUsputfWgpEKAeBLkd+laYxYAIBkKkByZ1G9W4AA/GhSXmpR71UAAL50gHtj"
        . "mPq2oHYA369lQgAoqfLza1nfZVg7gNK3aX0XAQD4hdPl964ADii30aX8RwBsmEfX2wYI2yAIQBhdggDM86RLCIDGYfT4"
        . "c+f9IwA8V1A1N0wQgLl0CQMQQ5enEAAr3jZATCJVs1cIAjCbrrcN4BPDBZAg1QNAog9dMU30AOyegdTMm0gS5r3Ei1R5"
        . "JOoBpFLpe6PaO7SUmBkBAHw86NIDSBmbfr8+ffr08jAHG7MiAMDFAqr8Zzdh7wnFTPObk0CXbz8dCgjm20WqI4CUkbWa"
        . "POkyaJLt7VtDO8jNhgAAHv5Ubb3IAsA/m4zCnzt37owtIAxrDH8nFhBAzHT4lQCcAdna3rrt2NE8pQAA/lupSvAwAjhH"
        . "4p85csT2yK29zS0gD1JzACTQZQCwnsyJf2Tv3iO7wluZoxoBYOsCugr0RWgxdTKJj8NjHbg+9F3pmyIAQEItACf0ANJh"
        . "t2058Xft+g50/Xp/6zesRgnzfsJmquJOcObAPFsc/og+PEY44NiSkb4BAjiwII6qdA5AB3BAF56Nv27dOju7u/bQEKbv"
        . "q4IDm9OpmrO1EQsARdAKah8BcMIfBdkdvWvfXGbyiw4EsJaqOZt1AEDgeMuWe/0k/NGj3xy1yy/v2tjUYgSAtXOoWmkA"
        . "kDAOGEAXngRnZXd3tJtYKqlXAJQDffkR90nwfNC+fPtyR5lJexkAMGclVXlxegAoQ8frAFAlPoqOZV/eWmQKAQLIo2rx"
        . "Wi5Ah1vEAJJ93cXv23cYy/5JV1MIAKBwMV0cALQi39bnX3fxJPjh5ctZAnH9AcBvml/XlT92X3fxy1lBFvjv6iGANVR5"
        . "lXIAYEHaZWRAlfiIwJG3BQCwxouuwkZGae1/nRvfED54eTBReRu+BADgtYcuIwAx46AHYC8fRw8O/olV8P7R1jwJage4"
        . "YgSARsGB74gBOD65ehR+P6t2D1rL+ZUBAJxdSFX8GqMUQBnetcPXn8/GN4qOCR7yTIKE+aDuAFCGB9Yd/YZNAHv5OO4q"
        . "nfavHsnvNQsALIynauPZRlVmS/+7droCINnnRkdq99CNlwUIYCdVfc42MAKAMtQBoMsn9uO4q3Va9YCfBQAQv5GqqgBQ"
        . "hhPzSQViANZ9Nvb3oNWreVYBAviWKu8qAKgMy+3y89n4P5HL1wUnWv2otYSHBQDwszdV6+OrACAL7trhCggO3q+PT0L/"
        . "gAS/Hm/GwwKeAGhndfRh7ABrABsexT6O9YPz40/4AXivpyr256oA8McOo5/YHyYNqL9+XXQk50d8hhECyKYqtrIaABoG"
        . "XcuD7Zfr4hvC5+YSglxnHsuyhPkwO5aqjOoOIAKZ28jyJ8GGDOjis3J+NK7uL94RQAZV22sCQE9CFm5dnzx8sKpdu1XY"
        . "AW54AOBTBAAQm0NV0Z2aAPBjiM07n3Rd/fDB9+1YA3DoH7FyH/fgMwc+zNhOlSq7Qc23efghwMbarXW7R4+OOzsfJ8EP"
        . "sdr9hU2dqxAAcnZQpbrTgHafKcVPY1JRm/5fPn6cezzXEB4AvrTgBaCiaj4dAEWX4DNXojat/7P7x9xDHIB/1f2FKwDs"
        . "mE9XToPX3GmL5fBQaPPVX84HUWAi+LUZHwAVPX7kawGkEilj2WXWhJC/Dh3UAezefbBZnZ8QAGB+JFXLyl4DAHvHTp0u"
        . "XHBxidC6Pz8NkVkJBAB1KBk45eogl1mzoqMnaH/ThT94mg+AZeQyqgJqA5BCL/btcjVpUNqiTQAQHVT8p2kAywKoOl/W"
        . "kPqT4PJlnf591f3UkrRFiCAoKKj4f6dZWfMowtoAMqkAaAo0GHEnMzQ09FQaWOCCCCKKf7uG41uJ+AAEZFKVFEkBgOXA"
        . "6as7ZQFJSaGhIUuAAFVBUERE8R/XTludtpou4zGILO9voSrpakPKWmAz8NNKKJ6AzKTQEGIBAThvBbr2hZgPQGYSVaH3"
        . "awBAW8QfDLjRG8YEAGyBHLAWAEBE8fNrVla/9OCzGlrCj6AppAYAaH2LTpWVaFDPjww4vwXl4CQuw2gEAFVg9Ysbn/sB"
        . "y6QQuqoB4NYffiO7d8b2HcQCqIIlS0gnohy4n4YU1L0LEUAoPf6pqgCo9QeUxq/Pjs3YXqRCAOdxDsACkgNthLOV1XQL"
        . "PveElnABNKVdMAJArd/+49I+fbzXx8bmFBWpoAzPIwtwGRILtH+gEuDzXGB5qo4AqPiaDC8922fnt3DDXsUCfRlqn1v9"
        . "0obHWUwAgP9M0yIOAGr9fqWlM+GZeeO3rAWwjHAscEGzSPv82nQRPweWLKJLDwDuy0eNr1js5bUHASCCDMjBfDQKtiSF"
        . "IAvwNIyI+INPE2KAk/T4LiwA2o+3HlaRDjuHXnvOXkEWeMNN+3aUg2VoHAIBWRAiop1f8nkyg3/a0X0TVSwALr4TFbB3"
        . "m7d4jddZ2FDY6O0NjxM5MArwNEwKxUsSlKHW/WUPXhsU8LQ5Yhas5zXL5SQAoDvgDuOfJaTHrZ2zshBZsHAnqoLsjJwd"
        . "uAzJPAYjIQfaP18247VfCu98BmyiAkQDAJwy7+j4+0V4fxMH+/esBbpGULHDiFgAOZhg14PnXqWY6VkWVBuAxGbU1N/h"
        . "FWLCgs3psH8OAHsWshbEblepItlORGvipllBaSP5btfKmRYVE9ANTY0CgMZDb/byLwCABHiFg3PANgIA5KBRwO3ECf9v"
        . "w3fDGso7MFKL7meqC0bbwOY3b8J7fHiNnJCwOS4OtvYLORZkFO1gLSCd6HKhH+8Nc7irb5vsXiNBdIR2fq9XMb1m+1z0"
        . "KMA5AAvyCvWdiHJAVqQAkoNBF7qYcAYVikATnlkchFZzjtBQW7QyLAyOuNQAoC8CA8CpJYMuTHEy4Y0BfGWSpUiO1xZH"
        . "GDFoi13iV4TDIScgwAD+8IaVFAGnD3AjkiI4Nej+lL6mvDORMvK2lxSpnrFBxcVaLY6tLS6OSFrj6bctLAwTIAtIH8Tp"
        . "+4AsCBlFKjKOk0Lcr3ZxMu0ErJhpoVFEqdXKuJw08F2rDUpTrUn0W6rcBicaPVcggNk4B1vhFSeZRV66cQyzCOfgvPv9"
        . "q53kJp7AhWE4NkuRkqIuUaf4zoMDbErfwKhkP2V4+DYA8JwbA+d8fDxwHyxAAHkIAMYxAMAwLMJ3ZpllIxqa/g4ZW4A+"
        . "dCKffKVEBS5Fp62V4cSCmBhDGcalwzBEjbjHOAd3kP1S0z+4k7UtUejDHwuErxuAQAnHbUkOYkgZQg7wMMwzzCLIgUq1"
        . "rKwM7Be/0Xce3cGCVLVanQqfXWECONyvVOIcrMBVAGd9iAWQg5UkBztJDmAXY0SDNz1QAt/8aVwxAHxwFhWlsyB8A8qB"
        . "rg/YHLB9QHIQG9u7d+VXb2K/oQ5LXNWYAADAAlwFpAyRA4mUPsjuXfnpQIkZDrxJmGZD1FkEIIUAAEH4BgIwl+2DE2hF"
        . "XKufRagKbwzoa57zPKgM2CokOfD1JX0AjajrA3+jHCy8Et/nRmUnmbk+kUS9mJqFaoALsGFeWLUiWMuuB/HxpcPfN+M3"
        . "aZggRQ9AqjDcuBFPsNMYAGZeKf24vcysnyaKmXElJYoUPYChETGADwZIwEWQt3hmYemAD8z8ZSScgPios0ZhGAQoBVUd"
        . "IACLCyuGj7Ix02kyDoGcEX2ucVVwAKo7AHdFeSsrPm7vVC9fJIoZeQswoRsHIAy1AanCAlSFcelxFZ/162j2o52Gx2/R"
        . "YNeSwG5LOQ7oAMCChAUnnn3Wry9jdveN9l+sxyhKjpH1cAN3EBT4ezx7Nr59x3oMr3sV0LLn1/cuBfqFb8MLMtwS9Orl"
        . "Mzvx5u9THR1keJOmfoUQZN17TvQDCLgtgioIe/XqZq/xjg5OTD1ffZUXIuN6jpn43xkzZrQa6tjcwdqG3Rw3XX8DLscw"
        . "oDA5uV0AAAAASUVORK5CYII="
    )
    switch id {
        case "google":
            return google
        case "bing":
            return bing
    }
    return ""
}

; 返回**正好 px×px** 的 Gdip 位图（0 = 取不到）。
;   ⚠️ 返回的位图归缓存所有：只能拿去画，不得 Dispose / 改像素；整批释放走 LauncherEngineIconRelease。
LauncherEngineIconBitmap(id, px) {
    global LauncherEngineIconBitmaps
    px := Round(px)
    if (px < 8 || !LauncherEngineIconKnown(id))
        return 0
    key := id "|" px
    if LauncherEngineIconBitmaps.Has(key)
        return LauncherEngineIconBitmaps[key]
    bmp := 0
    try bmp := LauncherEngineIconRender(id, px)
    catch as err {
        bmp := 0
        DebugLog("启动器: 引擎图标解码失败 [" id "] - " err.Message)
    }
    LauncherEngineIconBitmaps[key] := bmp
    return bmp
}

; base64 → 源位图 → px×px（高质量重采样；源图带 alpha，必须清成透明再画）
LauncherEngineIconRender(id, px) {
    b64 := LauncherEngineIconPng(id)
    if (b64 = "")
        return 0
    LauncherPaintEnsure()        ; Gdip 必须先启动，否则下面「从流建位图」必然失败
    src := LauncherEngineIconDecode(b64)
    if !src
        return 0
    LauncherPaintEnsure()
    dst := Gdip_CreateBitmap(px, px)
    if !dst {
        Gdip_DisposeImage(src)
        return 0
    }
    g := Gdip_GraphicsFromImage(dst)
    if !g {
        Gdip_DisposeImage(dst)
        Gdip_DisposeImage(src)
        return 0
    }
    DllCall("gdiplus\GdipGraphicsClear", "ptr", g, "uint", 0)
    Gdip_SetInterpolationMode(g, 7)      ; HighQualityBicubic
    Gdip_SetSmoothingMode(g, 4)
    Gdip_DrawImage(g, src, 0, 0, px, px)
    Gdip_DeleteGraphics(g)
    Gdip_DisposeImage(src)
    return dst
}

; 整批释放（窗口关闭 / 图标缓存失效时调，与 LauncherIconCacheRelease 同步）
LauncherEngineIconRelease() {
    global LauncherEngineIconBitmaps
    for key, bmp in LauncherEngineIconBitmaps
        if bmp
            try Gdip_DisposeImage(bmp)
    LauncherEngineIconBitmaps := Map()
}

; base64 文本 → GDI+ 位图（0 = 失败）。
;   ⚠️ 不用库里的 Gdip_BitmapFromBase64：它按 v1 的 DllCall 口径写（"PtrP" 传真值），
;      在 v2 下永远写不回指针，实测恒返回 0；且它用 StrPtr 喂 CryptStringToBinary 的
;      ANSI 版，UTF-16 的字符串会被当作 "i\0V\0…" 解析。这里显式用 W 版 + "wstr"。
LauncherEngineIconDecode(b64) {
    size := 0
    if !DllCall("crypt32\CryptStringToBinaryW", "wstr", b64, "uint", 0, "uint", 0x01
        , "ptr", 0, "uint*", &size, "ptr", 0, "ptr", 0)
        return 0
    if (size < 1)
        return 0
    buf := Buffer(size, 0)
    if !DllCall("crypt32\CryptStringToBinaryW", "wstr", b64, "uint", 0, "uint", 0x01
        , "ptr", buf, "uint*", &size, "ptr", 0, "ptr", 0)
        return 0
    stream := DllCall("shlwapi\SHCreateMemStream", "ptr", buf, "uint", size, "ptr")
    if !stream
        return 0
    bmp := 0
    DllCall("gdiplus\GdipCreateBitmapFromStream", "ptr", stream, "ptr*", &bmp)
    ObjRelease(stream)
    return bmp
}
