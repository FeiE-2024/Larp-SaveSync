# ============================================================================
#  SaveSync GUI —— 白色现代简约主题
#  三个标签页：存档同步 / 键位迁移 / 导入导出
# ============================================================================

[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="SaveSync — GTA6 存档 · 键位工具" Height="760" Width="1080"
        MinHeight="640" MinWidth="980"
        WindowStartupLocation="CenterScreen" Background="#FFFFFFFF"
        FontFamily="Microsoft YaHei UI" FontSize="13" UseLayoutRounding="True"
        TextOptions.TextFormattingMode="Display">
  <Window.Resources>
    <SolidColorBrush x:Key="Ink" Color="#FF16181D"/>
    <SolidColorBrush x:Key="Muted" Color="#FF6B7280"/>
    <SolidColorBrush x:Key="Hair" Color="#FFE6E8EC"/>
    <SolidColorBrush x:Key="Accent" Color="#FF111827"/>
    <SolidColorBrush x:Key="Soft" Color="#FFF7F8FA"/>

    <Style TargetType="TextBlock">
      <Setter Property="Foreground" Value="{StaticResource Ink}"/>
      <Setter Property="TextOptions.TextFormattingMode" Value="Display"/>
    </Style>
    <Style x:Key="H1" TargetType="TextBlock">
      <Setter Property="FontSize" Value="20"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Foreground" Value="{StaticResource Ink}"/>
    </Style>
    <Style x:Key="Sub" TargetType="TextBlock">
      <Setter Property="Foreground" Value="{StaticResource Muted}"/><Setter Property="FontSize" Value="12"/>
    </Style>
    <Style x:Key="SectionTitle" TargetType="TextBlock">
      <Setter Property="FontSize" Value="14"/><Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Margin" Value="0,0,0,8"/>
    </Style>

    <Style TargetType="Button">
      <Setter Property="Background" Value="#FFFFFFFF"/>
      <Setter Property="Foreground" Value="{StaticResource Ink}"/>
      <Setter Property="BorderBrush" Value="#FFD5D9E0"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Padding" Value="16,7"/>
      <Setter Property="Margin" Value="0,0,8,0"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="6" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="bd" Property="Background" Value="#FFF2F4F7"/>
                <Setter TargetName="bd" Property="BorderBrush" Value="#FFBFC5CF"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="bd" Property="Background" Value="#FFE9ECF1"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter TargetName="bd" Property="Opacity" Value="0.45"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Primary" TargetType="Button" BasedOn="{StaticResource {x:Type Button}}">
      <Setter Property="Background" Value="#FF111827"/>
      <Setter Property="Foreground" Value="#FFFFFFFF"/>
      <Setter Property="BorderBrush" Value="#FF111827"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}"
                    BorderThickness="1" CornerRadius="6" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="bd" Property="Background" Value="#FF232B36"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="bd" Property="Background" Value="#FF000000"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="bd" Property="Opacity" Value="0.4"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="ComboBox">
      <Setter Property="Height" Value="30"/><Setter Property="Padding" Value="8,2"/>
      <Setter Property="Background" Value="#FFFFFFFF"/><Setter Property="BorderBrush" Value="#FFD5D9E0"/>
      <Setter Property="Foreground" Value="{StaticResource Ink}"/>
    </Style>
    <Style TargetType="CheckBox">
      <Setter Property="Foreground" Value="{StaticResource Ink}"/><Setter Property="VerticalAlignment" Value="Center"/>
    </Style>
    <Style TargetType="RadioButton">
      <Setter Property="Foreground" Value="{StaticResource Ink}"/><Setter Property="VerticalAlignment" Value="Center"/>
      <Setter Property="Margin" Value="0,0,18,0"/>
    </Style>

    <Style TargetType="DataGrid">
      <Setter Property="Background" Value="#FFFFFFFF"/>
      <Setter Property="Foreground" Value="{StaticResource Ink}"/>
      <Setter Property="RowBackground" Value="#FFFFFFFF"/>
      <Setter Property="AlternatingRowBackground" Value="#FFFBFCFD"/>
      <Setter Property="GridLinesVisibility" Value="Horizontal"/>
      <Setter Property="HorizontalGridLinesBrush" Value="#FFEEF0F3"/>
      <Setter Property="BorderBrush" Value="{StaticResource Hair}"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="HeadersVisibility" Value="Column"/>
      <Setter Property="AutoGenerateColumns" Value="False"/>
      <Setter Property="IsReadOnly" Value="True"/>
      <Setter Property="CanUserAddRows" Value="False"/>
      <Setter Property="SelectionMode" Value="Single"/>
      <Setter Property="RowHeight" Value="30"/>
      <Setter Property="HorizontalScrollBarVisibility" Value="Auto"/>
    </Style>
    <Style TargetType="DataGridColumnHeader">
      <Setter Property="Background" Value="#FFF7F8FA"/>
      <Setter Property="Foreground" Value="{StaticResource Muted}"/>
      <Setter Property="Padding" Value="10,7"/>
      <Setter Property="BorderThickness" Value="0,0,0,1"/>
      <Setter Property="BorderBrush" Value="{StaticResource Hair}"/>
      <Setter Property="FontWeight" Value="SemiBold"/><Setter Property="FontSize" Value="12"/>
    </Style>
    <Style TargetType="DataGridCell">
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Padding" Value="10,0"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="DataGridCell">
            <Border Background="Transparent" Padding="{TemplateBinding Padding}">
              <ContentPresenter VerticalAlignment="Center"/>
            </Border>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="TabControl">
      <Setter Property="Background" Value="#FFFFFFFF"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Padding" Value="0"/>
    </Style>
    <Style TargetType="TabItem">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TabItem">
            <Border x:Name="bd" Background="Transparent" Padding="18,9" Margin="0,0,4,0" CornerRadius="6">
              <ContentPresenter ContentSource="Header" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsSelected" Value="True">
                <Setter TargetName="bd" Property="Background" Value="#FFF2F4F7"/>
                <Setter Property="Foreground" Value="{StaticResource Ink}"/>
                <Setter Property="FontWeight" Value="SemiBold"/>
              </Trigger>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="bd" Property="Background" Value="#FFFAFBFC"/>
              </Trigger>
              <Trigger Property="IsSelected" Value="False">
                <Setter Property="Foreground" Value="{StaticResource Muted}"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="TextBox">
      <Setter Property="Background" Value="#FFFFFFFF"/><Setter Property="BorderBrush" Value="#FFD5D9E0"/>
      <Setter Property="Padding" Value="8,6"/><Setter Property="Foreground" Value="{StaticResource Ink}"/>
    </Style>
    <Style TargetType="ListBox">
      <Setter Property="Background" Value="#FFFFFFFF"/><Setter Property="BorderBrush" Value="{StaticResource Hair}"/>
      <Setter Property="Foreground" Value="{StaticResource Ink}"/>
    </Style>
  </Window.Resources>

  <Grid>
    <Grid.RowDefinitions>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="*"/>
      <RowDefinition Height="Auto"/>
    </Grid.RowDefinitions>

    <!-- 顶栏 -->
    <Border Grid.Row="0" Background="#FFFFFFFF" BorderBrush="{StaticResource Hair}" BorderThickness="0,0,0,1" Padding="24,18,24,14">
      <DockPanel>
        <StackPanel Orientation="Horizontal" DockPanel.Dock="Left" VerticalAlignment="Center">
          <TextBlock Text="SaveSync" Style="{StaticResource H1}"/>
          <TextBlock Text="GTA6 · larp 存档与键位工具" Style="{StaticResource Sub}" VerticalAlignment="Bottom" Margin="10,0,0,3"/>
        </StackPanel>
        <StackPanel Orientation="Horizontal" DockPanel.Dock="Right" HorizontalAlignment="Right" VerticalAlignment="Center">
          <TextBlock Text="扫描" Style="{StaticResource Sub}" VerticalAlignment="Center" Margin="0,0,8,0"/>
          <ComboBox x:Name="RootBox" Width="84" IsEditable="True" ToolTip="选盘符，或直接输入任意根目录"/>
          <Button x:Name="BtnScan" Content="扫描" Margin="8,0,0,0" ToolTip="只扫这一层"/>
          <Button x:Name="BtnScanDeep" Content="深度扫描" Margin="6,0,0,0" ToolTip="任意层级找所有带 data\7952987A 的目录（最多 4 层）"/>
          <Button x:Name="BtnPickDir" Content="选目录…" Margin="6,0,0,0" ToolTip="手动指定一个游戏根目录"/>
        </StackPanel>
      </DockPanel>
    </Border>

    <!-- 主体 -->
    <TabControl Grid.Row="1" x:Name="Tabs" Margin="24,12,24,0">
      <!-- ============ 存档同步 ============ -->
      <TabItem Header="存档同步">
        <Grid Margin="0,10,0,0">
          <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="170"/>
          </Grid.RowDefinitions>

          <StackPanel Grid.Row="0" Orientation="Horizontal" Margin="0,0,0,10">
            <TextBlock Text="策略" Style="{StaticResource Sub}" VerticalAlignment="Center" Margin="0,0,10,0"/>
            <RadioButton x:Name="RbLongest" Content="每个对象取最长的（全场 vN 最高）" GroupName="mode" IsChecked="True"/>
            <RadioButton x:Name="RbSingle" Content="全部从指定母本复制" GroupName="mode"/>
          </StackPanel>

          <TextBlock Grid.Row="1" Style="{StaticResource Sub}" Margin="0,0,0,6"
                     Text="勾选 = 参与同步；● = 母本（仅「单一母本」策略下有意义）。只碰 data\7952987A\saves，设置与修改器一律不动。"/>

          <DataGrid Grid.Row="2" x:Name="GridDirs" Margin="0,0,0,10">
            <DataGrid.Columns>
              <DataGridTemplateColumn Header="母本" Width="52">
                <DataGridTemplateColumn.CellTemplate>
                  <DataTemplate><RadioButton GroupName="src" IsChecked="{Binding IsSource, Mode=TwoWay}" HorizontalAlignment="Center" Margin="0"/></DataTemplate>
                </DataGridTemplateColumn.CellTemplate>
              </DataGridTemplateColumn>
              <DataGridTemplateColumn Header="参与" Width="52">
                <DataGridTemplateColumn.CellTemplate>
                  <DataTemplate><CheckBox IsChecked="{Binding IsTarget, Mode=TwoWay}" HorizontalAlignment="Center"/></DataTemplate>
                </DataGridTemplateColumn.CellTemplate>
              </DataGridTemplateColumn>
              <DataGridTextColumn Header="目录" Binding="{Binding Name}" Width="180"/>
              <DataGridTextColumn Header="构建" Binding="{Binding Build}" Width="150"/>
              <DataGridTextColumn Header="最长版本" Binding="{Binding VersionText}" Width="90"/>
              <DataGridTextColumn Header="大小" Binding="{Binding SizeText}" Width="90"/>
              <DataGridTextColumn Header="对象" Binding="{Binding ObjText}" Width="*"/>
              <DataGridTextColumn Header="最后写入" Binding="{Binding WroteText}" Width="120"/>
            </DataGrid.Columns>
          </DataGrid>

          <StackPanel Grid.Row="3" Orientation="Horizontal" Margin="0,0,0,10">
            <Button x:Name="BtnPreview" Content="预演"/>
            <Button x:Name="BtnSync" Content="同步" Style="{StaticResource Primary}"/>
            <Button x:Name="BtnRollback" Content="回滚上次"/>
            <Button x:Name="BtnOpenSaves" Content="打开存档目录"/>
            <Button x:Name="BtnRepairSaves" Content="修复保存存档" Style="{StaticResource Primary}"/>
            <Button x:Name="BtnCheckSaves" Content="体检存档"/>
          </StackPanel>

          <TextBlock Grid.Row="4" x:Name="ResultTitle" Style="{StaticResource Sub}" Margin="0,0,0,6" TextWrapping="Wrap"
                     Text="选好策略后点「预演」"/>

          <DataGrid Grid.Row="5" x:Name="GridDiff">
            <DataGrid.Columns>
              <DataGridTextColumn Header="存档对象" Binding="{Binding Obj}" Width="320"/>
              <DataGridTextColumn Header="目标目录" Binding="{Binding Dst}" Width="180"/>
              <DataGridTextColumn Header="来源" Binding="{Binding From}" Width="180"/>
              <DataGridTextColumn Header="版本" Binding="{Binding Ver}" Width="80"/>
              <DataGridTextColumn Header="动作" Binding="{Binding Action}" Width="*"/>
            </DataGrid.Columns>
          </DataGrid>
        </Grid>
      </TabItem>

      <!-- ============ 键位迁移 ============ -->
      <TabItem Header="键位迁移">
        <Grid Margin="0,10,0,0">
          <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/><RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/><RowDefinition Height="200"/>
          </Grid.RowDefinitions>

          <TextBlock Grid.Row="0" Style="{StaticResource Sub}" TextWrapping="Wrap" Margin="0,0,0,10"
                     Text="从任意一个已安装的 larp 目录复制键位到其它目录。左侧选来源（· 单选），右侧勾选要写入的目标。两种格式自动互转：controls.ini（LarpCity v1.3.x）⇄ bindings.ini（larp amd-4.6.x / v1.2.x）。写入前会自动备份成 .bak-时间戳。"/>

          <Grid Grid.Row="1">
            <Grid.ColumnDefinitions>
              <ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/><ColumnDefinition Width="*"/>
            </Grid.ColumnDefinitions>

            <DockPanel Grid.Column="0">
              <TextBlock DockPanel.Dock="Top" Text="来源（只选一个）" Style="{StaticResource SectionTitle}"/>
              <DataGrid x:Name="GridKeySrc" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
                <DataGrid.Columns>
                  <DataGridTemplateColumn Header="来源" Width="46">
                    <DataGridTemplateColumn.CellTemplate>
                      <DataTemplate><RadioButton GroupName="keysrc" IsChecked="{Binding IsSource, Mode=TwoWay}" HorizontalAlignment="Center" Margin="0"/></DataTemplate>
                    </DataGridTemplateColumn.CellTemplate>
                  </DataGridTemplateColumn>
                  <DataGridTextColumn Header="目录" Binding="{Binding Name}" Width="142"/>
                  <DataGridTextColumn Header="文件" Binding="{Binding FileText}" Width="98"/>
                  <DataGridTextColumn Header="动作数" Binding="{Binding CountText}" Width="54"/>
                  <DataGridTextColumn Header="更新" Binding="{Binding WroteText}" Width="118"/>
                </DataGrid.Columns>
              </DataGrid>
            </DockPanel>

            <StackPanel Grid.Column="1" VerticalAlignment="Center" Margin="14,18,14,0">
              <TextBlock Text="→" FontSize="22" Foreground="#FF9AA3AF" HorizontalAlignment="Center"/>
            </StackPanel>

            <DockPanel Grid.Column="2">
              <TextBlock DockPanel.Dock="Top" Text="目标（可多选）" Style="{StaticResource SectionTitle}"/>
              <DataGrid x:Name="GridKeyDst" ScrollViewer.HorizontalScrollBarVisibility="Disabled">
                <DataGrid.Columns>
                  <DataGridTemplateColumn Header="写入" Width="52">
                    <DataGridTemplateColumn.CellTemplate>
                      <DataTemplate><CheckBox IsChecked="{Binding IsTarget, Mode=TwoWay}" HorizontalAlignment="Center"/></DataTemplate>
                    </DataGridTemplateColumn.CellTemplate>
                  </DataGridTemplateColumn>
                  <DataGridTextColumn Header="目录" Binding="{Binding Name}" Width="142"/>
                  <DataGridTextColumn Header="文件" Binding="{Binding FileText}" Width="98"/>
                  <DataGridTextColumn Header="动作数" Binding="{Binding CountText}" Width="54"/>
                  <DataGridTextColumn Header="更新" Binding="{Binding WroteText}" Width="118"/>
                </DataGrid.Columns>
              </DataGrid>
            </DockPanel>
          </Grid>

          <StackPanel Grid.Row="2" Orientation="Horizontal" Margin="0,12,0,10">
            <Button x:Name="BtnKeyPreview" Content="对比差异"/>
            <Button x:Name="BtnKeyApply" Content="迁移到目标" Style="{StaticResource Primary}"/>
            <Button x:Name="BtnKeyOpen" Content="打开键位文件"/>
          </StackPanel>

          <DataGrid Grid.Row="3" x:Name="GridKeyDiff">
            <DataGrid.Columns>
              <DataGridTextColumn Header="动作" Binding="{Binding Action}" Width="170"/>
              <DataGridTextColumn Header="说明" Binding="{Binding Label}" Width="150"/>
              <DataGridTextColumn Header="目标目录" Binding="{Binding Dst}" Width="170"/>
              <DataGridTextColumn Header="当前" Binding="{Binding From}" Width="150"/>
              <DataGridTextColumn Header="迁移后" Binding="{Binding To}" Width="*"/>
            </DataGrid.Columns>
          </DataGrid>
        </Grid>
      </TabItem>

      <!-- ============ 导入导出 ============ -->
      <TabItem Header="导入导出">
        <Grid Margin="0,10,0,0">
          <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/>
          </Grid.RowDefinitions>

          <!-- 存档包 -->
          <Border Grid.Row="0" Background="{StaticResource Soft}" BorderBrush="{StaticResource Hair}" BorderThickness="1"
                  CornerRadius="10" Padding="18,16" Margin="0,0,0,14">
            <Grid>
              <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
              <TextBlock Grid.Row="0" Text="存档包  (.gtasaves)" Style="{StaticResource SectionTitle}" Margin="0,0,0,4"/>
              <TextBlock Grid.Row="1" TextWrapping="Wrap" Style="{StaticResource Sub}" Margin="0,0,0,12"
                         Text="把一个目录的整份存档打成 zip 备份，或把备份灌回任意目录。导入前目标现存存档会整体备份成 saves.before-import-时间戳。"/>
              <StackPanel Grid.Row="1" Orientation="Horizontal" VerticalAlignment="Bottom" Margin="0,34,0,0">
                <ComboBox x:Name="PackSrcBox" Width="250" Margin="0,0,8,0"/>
                <Button x:Name="BtnExportSaves" Content="导出存档包…" Style="{StaticResource Primary}"/>
                <Button x:Name="BtnImportSaves" Content="导入存档包…"/>
                <TextBlock x:Name="PackInfo" Style="{StaticResource Sub}" VerticalAlignment="Center" Margin="10,0,0,0"/>
              </StackPanel>
            </Grid>
          </Border>

          <!-- 键位包 -->
          <Border Grid.Row="1" Background="{StaticResource Soft}" BorderBrush="{StaticResource Hair}" BorderThickness="1"
                  CornerRadius="10" Padding="18,16" Margin="0,0,0,14">
            <Grid>
              <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
              <TextBlock Grid.Row="0" Text="键位包  (.gtakeys)" Style="{StaticResource SectionTitle}" Margin="0,0,0,4"/>
              <TextBlock Grid.Row="1" TextWrapping="Wrap" Style="{StaticResource Sub}" Margin="0,0,0,12"
                         Text="把某个目录的键位配置存成 JSON（两种格式都能存），再一键恢复到任意目录；适合分享自己的键位方案。"/>
              <StackPanel Grid.Row="1" Orientation="Horizontal" VerticalAlignment="Bottom" Margin="0,34,0,0">
                <ComboBox x:Name="KeyPackSrcBox" Width="250" Margin="0,0,8,0"/>
                <Button x:Name="BtnExportKeys" Content="导出键位包…" Style="{StaticResource Primary}"/>
                <Button x:Name="BtnImportKeys" Content="导入键位包…"/>
                <TextBlock x:Name="KeyPackInfo" Style="{StaticResource Sub}" VerticalAlignment="Center" Margin="10,0,0,0"/>
              </StackPanel>
            </Grid>
          </Border>

          <DockPanel Grid.Row="2">
            <TextBlock DockPanel.Dock="Top" Text="记录" Style="{StaticResource SectionTitle}"/>
            <ListBox x:Name="LogBox" FontFamily="Consolas, Microsoft YaHei UI" FontSize="12"/>
          </DockPanel>
        </Grid>
      </TabItem>
    </TabControl>

    <!-- 状态栏 -->
    <Border Grid.Row="2" Background="#FFFFFFFF" BorderBrush="{StaticResource Hair}" BorderThickness="0,1,0,0" Padding="24,10">
      <DockPanel>
        <TextBlock x:Name="StatusText" Style="{StaticResource Sub}" Text="就绪"/>
        <ProgressBar x:Name="Bar" DockPanel.Dock="Right" Width="180" Height="4" VerticalAlignment="Center"
                     Background="Transparent" Foreground="#FF111827" BorderThickness="0" Visibility="Collapsed"/>
      </DockPanel>
    </Border>
  </Grid>
</Window>
'@